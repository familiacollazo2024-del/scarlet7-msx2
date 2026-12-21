; =============================================================================
; Scarlet 7 - MSX2 engine: smooth parallax scroll (R#18 per band) and
; sprite mode 2 (GRAPHIC 3), no sprite flicker.
;
; Runs from RAM at #C000 (copied from ROM bank 2 by install.asm).
; The patched game calls the jump table below instead of the BIOS VRAM
; routines. On an MSX1 every entry points back to the BIOS, so the game
; behaves exactly like the original.
;
; How it works on MSX2 (V9938 or later):
;  * The name table (#3800-#3AFF) and the game's mode-1 sprite table
;    (#1C00-#1C7F) live in RAM shadows. Writes mark rows dirty; the
;    VBlank interrupt uploads them, so the screen never changes mid-frame.
;  * The game shifts each parallax layer 8 px at a time (S4AC6: ground row
;    15 every call, trees rows 13-14 every 2nd, mountains rows 10-12 every
;    4th). Between steps R#18 moves each band smoothly: the ground phase q
;    (-7..+8 px, 8.8 fixed point) advances at a speed that follows the game
;    (PI loop on q when a step arrives); trees and mountains are derived from
;    it at 1/2 and 1/4 speed, locked to their own steps. Line interrupts
;    change R#18 at lines 80, 104, 120 and 128.
;  * Pacing: the game is CPU-paced; its main loop wasted ~40% in a padding
;    delay (5D93). That delay is removed and W_SCROLL paces the main loop
;    at the original's 22.5 steps/s (8 frames per 3 steps at 60 Hz), so the
;    ground moves a constant 3 px a frame. The game's other busy waits
;    (DELAY_HL) are shortened to make up for the time the interrupt takes.
;  * GRAPHIC 3: sprite mode 2, 8 sprites a line. Sprite colours at #1C00,
;    attributes at #1E00 (R#5=#3F). Slots 0-17 are black masks that hide the
;    0-8 px the bands move at the screen edges (window x = 8..247, lines
;    0-127). Game sprites are compensated for their band's R#18 shift.
; =============================================================================

        org #C000

; ---- jump table: fixed addresses, the ROM patch calls these ---------------
J_WRTVRM:   jp W_WRTVRM         ; C000
J_RDVRM:    jp W_RDVRM          ; C003
J_LDIRVM:   jp W_LDIRVM         ; C006
J_LDIRMV:   jp W_LDIRMV         ; C009
J_FILVRM:   jp W_FILVRM         ; C00C
J_WRTVDP:   jp W_WRTVDP         ; C00F
J_SCROLL:   jp W_SCROLL         ; C012
J_FLICK:    jp W_FLICK          ; C015
CHAIN:      ret                 ; C018 game's 7F63 writes "jp KEYI_HANDLER" here
            nop
            nop
J_INIT:     jp INIT             ; C01B
J_SHROW:    jp W_SHROW          ; C01E patched over S4B89 (row shift of the scroll)
J_DELAY:    jp W_DELAY          ; C021 patched over DELAY_HL (47C2)

; ---- constants --------------------------------------------------------------
NTS     equ #D000               ; name table shadow, 768 bytes
SATS    equ #D300               ; game sprite table shadow (mode 1), 128
DIRTY   equ #D380               ; 24 row flags
CCACHE  equ #D3A0               ; 32 colour bytes as last written per slot
NEWC    equ #D3C0               ; 32 colour bytes of this frame
QTAB    equ #D3E0               ; q per band: 0 sky,1 mountains,2 trees,3 ground,4 hud
OSAT    equ #D400               ; mode-2 attribute table being built (129)
NQTAB   equ #D3E8               ; -q per band (5)
BANDY   equ #D500               ; per sprite Y: NQTAB entry of its band, 0 hidden
SRCTAB  equ #D700               ; ROM source of each 32-byte sprite pattern (32 words)
PCACHE  equ #D800               ; copy of the sprite patterns #1800-#1BFF (1K)
USEDB   equ #D600               ; USEDB+(NQTAB&255)+band: band has a visible sprite
CCUT    equ CCACHE+#300         ; #D6A0: colour-row cut per slot (0, k top, k+16 bottom)
SPL2    equ #DC00               ; per sprite Y: NQTAB entry of the lower band if it
SPLK    equ #DD00               ; crosses a split (else 0); SPLK: cut of the main part
XLX     equ #DE00               ; per slot (CCACHE index): the game's X of the entry
XLB     equ #DF00               ; per slot: its band (NQTAB entry), 0 = not simple
CAND    equ #D600               ; split sprites of this frame: SATS entry, band, slot

S4AC6   equ #4AC6               ; original scroll step
S4B8C   equ #4B8C               ; S4B89 after its first instruction
RG18SA  equ #FFF1
RG9SAV  equ #FFE8
STATFL  equ #F3E7
HKEYI   equ #FD9A
MSXVER  equ #002D

NMASK   equ 18                  ; mask sprites (slots 0..17)
MASKPAT equ 208                 ; full 16x16 block  (VRAM #1E80)
HALFPAT equ 212                 ; top 8 lines block (VRAM #1EA0)
HALFBOT equ 216                 ; bottom 8 lines block (VRAM #1EC0)
IRQ1    equ 75                  ; first line interrupt
IDLEF   equ 60                  ; frames without a step before masks go away
QTARGET equ #0200               ; ground q (8.8) wanted when a step arrives
VMIN    equ #0080               ; speed limits, 8.8 px/frame
VMAX    equ #0800
VSNAP   equ 32                 ; snap VE onto a whole pixel within 120/256

; ---- variables ----------------------------------------------------------------
ACTIVE: db 0            ; VDP set up in GRAPHIC 3 by us
HOLD:   db 0            ; main is inside the scroll step
COMMIT: db 0            ; a step is ready for the next VBlank
STEPS:  db 0            ; bit0 ground, bit1 trees, bit2 mountains stepped
FC:     db 0            ; VBlank counter
IDLE:   db 255          ; frames since the last step
ANYD:   db 0            ; some row is dirty
QG:     dw 0            ; ground phase q, signed 8.8 px (-7.0 .. +8.0)
VB:     dw #0300        ; ground speed, 8.8 px/frame (integral part of the PI)
VE:     dw #0300        ; speed used until the next step
NEXTT:  dw 0            ; frame (8.8, low 8 bits of FC) the next step is due
PACED:  db 0
PERIOD: dw #02AB        ; frames per step: 60/22.5 (50 Hz: 50/22.5)
PT:     db 0            ; 1: ground stepped once since the last tree step
PM:     db 0            ; 1: trees stepped once since the last mountain step
R18B:   db 0            ; user's vertical adjust (high nibble)
SPLIT:  db 0
INVB:   db 0            ; inside the VBlank part of the ISR
GIE:    db #20          ; the game's R#1 IE0 bit: its interrupt handler wanted
SCROLLING: db 0         ; masks + phases on
R18V:   db 0,0,0,0,0    ; R#18 per band (sky, mountains, trees, ground, hud)
NVIS:   db 0

; =============================================================================
; INIT: called once by the boot stub (page 0 = BIOS, page 2 = bank 2)
; =============================================================================
INIT:
        di
        ld a,(MSXVER)
        or a
        jr nz,INIT2
        ; ---- MSX1: route everything to the BIOS / original code -------------
        ld hl,M1TAB
        ld de,J_WRTVRM+1
        ld b,8
I1L:    ld a,(hl)
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        inc de
        djnz I1L
        ld hl,CHAIN             ; H.KEYI = jp CHAIN (game's music hook lands in CHAIN)
        jr SETHOOK
INIT2:
        ; ---- MSX2: clear shadows ---------------------------------------------
        ld hl,NTS
        ld de,NTS+1
        ld bc,#04FF
        ld (hl),0
        ldir
        ld hl,SATS
        ld de,SATS+1
        ld bc,127
        ld (hl),208
        ldir
        ld hl,SRCTAB
        ld de,SRCTAB+1
        ld bc,63
        ld (hl),0
        ldir
        ld hl,ISR
SETHOOK:
        ld a,#C3
        ld (HKEYI),a
        ld (HKEYI+1),hl
        ei
        ret

M1TAB:  dw #004D,#004A,#005C,#0059,#0056,#0047,S4AC6,M1_FLICK

M1_FLICK:
        in a,(#99)
        and #40
        ret

; =============================================================================
; VRAM wrappers (MSX2). Address regions, after masking to 14 bits:
;   #0000-#1BFF VRAM | #1C00-#1C7F SAT shadow | #1C80-#1FFF ignored (our
;   sprite tables live there) | #2000-#37FF VRAM | #3800-#3AFF NT shadow |
;   #3B00-#3FFF VRAM
; =============================================================================

; REGION: in HL = VRAM address; out HL masked, A = type (0 vram, 1 nt,
; 2 sat, 3 ignore), DE = bytes to the end of the region
REGION:
        ld a,h
        and #3F
        ld h,a
        cp #1C
        jr c,RG_V1C
        cp #20
        jr c,RG_1C
        cp #38
        jr c,RG_V38
        cp #3B
        jr c,RG_NT
        ld de,#4000
        jr RG_V
RG_V1C: ld de,#1C00
        jr RG_V
RG_V38: ld de,#3800
RG_V:   ex de,hl
        or a
        sbc hl,de
        ex de,hl
        xor a
        ret
RG_NT:  ld de,#3B00
        ex de,hl
        or a
        sbc hl,de
        ex de,hl
        ld a,1
        ret
RG_1C:  cp #1C
        jr nz,RG_IG
        ld a,l
        cp #80
        jr nc,RG_IG
        ld a,#80
        sub l
        ld e,a
        ld d,0
        ld a,2
        ret
RG_IG:  ld de,#2000
        ex de,hl
        or a
        sbc hl,de
        ex de,hl
        ld a,3
        ret

; MARKROW: HL = NT address (#3800-#3AFF), sets its row dirty. Keeps BC, DE.
MARKROW:
        ld a,l
        rlca
        rlca
        rlca
        and 7
        ld l,a
        ld a,h
        sub #38
        add a,a
        add a,a
        add a,a
        or l
        add a,DIRTY & 255
        ld l,a
        ld h,DIRTY / 256
        ld (hl),h
        ld (ANYD),a
        ret

; ---- WRTVRM: HL = address, A = value. Keeps BC, DE, HL ---------------------
W_WRTVRM:
        push hl
        push de
        ld e,a
        ld a,h
        and #3F
        ld h,a
        cp #38
        jr c,WW_LO
        cp #3B
        jr nc,WW_V
        ; name table
        add a,(NTS/256)-#38
        ld d,h
        ld h,a
        ld (hl),e
        ld h,d
        call MARKROW
        jr WW_END
WW_LO:  cp #1C
        jr nz,WW_V
        ld a,l
        cp #80
        jr nc,WW_END            ; #1C80-#1CFF: ours, ignore
        ld h,SATS/256
        ld (hl),e
        ld a,h
        ld (SDIRTY),a           ; nonzero: the game changed its sprites
        jr WW_END
WW_V:   cp #1D
        jr c,WW_V2
        cp #20
        jr c,WW_END             ; #1D00-#1FFF ignored
WW_V2:  ld a,h
        and #FC
        cp #18
        jr nz,WW_V3
        ld a,h                  ; sprite patterns: keep the cache in step
        add a,PCACHE/256-#18
        ld d,h
        ld h,a
        ld (hl),e
        ld h,d
        push hl
        call SLOTOF
        call SRCCLR
        pop hl
WW_V3:  ld a,l
        di
        out (#99),a
        ld a,h
        or #40
        out (#99),a
        ld a,e
        ei
        out (#98),a
WW_END: ld a,e
        pop de
        pop hl
        ret

; ---- RDVRM: HL = address -> A. Keeps BC, DE, HL ------------------------------
W_RDVRM:
        push hl
        push de
        call REGION
        or a
        jr z,WR_V
        dec a
        jr z,WR_NT
        dec a
        jr z,WR_S
        xor a
        jr WR_END
WR_NT:  ld a,h
        add a,(NTS/256)-#38
        ld h,a
        ld a,(hl)
        jr WR_END
WR_S:   ld h,SATS/256
        ld a,(hl)
        jr WR_END
WR_V:   ld a,l
        di
        out (#99),a
        ld a,h
        out (#99),a
        nop
        nop
        nop
        in a,(#98)
        ei
WR_END: pop de
        pop hl
        ret

; ---- block operations ---------------------------------------------------------
; Common driver. VA = VRAM address, RA = RAM address, CNT = bytes left,
; OP = 0 write RAM->VRAM, 1 read VRAM->RAM, 2 fill with FVAL.
VA:     dw 0
RA:     dw 0
CNT:    dw 0
OP:     db 0
FVAL:   db 0
SEGN:   dw 0

BLOCK:
BL_LP:  ld hl,(CNT)
        ld a,h
        or l
        ret z
        ld hl,(VA)
        call REGION             ; A type, DE = room in region, HL masked
        ld (VA),hl
        ld b,a
        ld hl,(CNT)
        or a
        sbc hl,de
        jr nc,BL_N1             ; CNT >= room: take room
        ld de,(CNT)
BL_N1:  ld (SEGN),de
        ld a,b
        or a
        jp z,BL_VRAM
        dec a
        jr z,BL_NT
        dec a
        jr z,BL_SAT
        ; ignored region: reads give 0
        ld a,(OP)
        cp 1
        jr nz,BL_NEXT
        ld hl,(RA)
        ld bc,(SEGN)
BL_Z:   ld (hl),0
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,BL_Z
        jr BL_NEXT
BL_SAT: ld hl,(VA)
        ld h,SATS/256
        ld a,h
        ld (SDIRTY),a
        jr BL_MEM
BL_NT:  ld a,1
        ld (NTMK),a
        ld hl,(VA)
        ld a,h
        add a,(NTS/256)-#38
        ld h,a
BL_MEM: ; HL = shadow address
        ld bc,(SEGN)
        ld a,(OP)
        or a
        jr z,BL_MW
        dec a
        jr z,BL_MR
        ; fill
        ld a,(FVAL)
BL_MF:  ld (hl),a
        inc hl
        dec bc
        ld e,a
        ld a,b
        or c
        ld a,e
        jr nz,BL_MF
        jr BL_NEXT
BL_MW:  ex de,hl
        ld hl,(RA)
        ldir
        jr BL_NEXT
BL_MR:  ld de,(RA)
        ldir
BL_NEXT:
        ld a,(NTMK)
        or a
        call nz,BL_MARK
        ld de,(SEGN)
        ld hl,(VA)
        add hl,de
        ld (VA),hl
        ld hl,(RA)
        add hl,de
        ld (RA),hl
        ld hl,(CNT)
        or a
        sbc hl,de
        ld (CNT),hl
        jp BL_LP

; mark NT rows VA..VA+SEGN-1 dirty (after the shadow was written)
NTMK:   db 0
BL_MARK:
        xor a
        ld (NTMK),a
        ld hl,(VA)
        push hl
        ld de,(SEGN)
        add hl,de
        dec hl                  ; last address of the segment
        ex (sp),hl
BL_MK:  push hl
        call MARKROW
        pop hl
        ld de,32
        add hl,de
        ld a,l
        and #E0
        ld l,a
        ex de,hl
        pop hl
        push hl
        or a
        sbc hl,de               ; last - row start
        ex de,hl
        jr nc,BL_MK
        pop hl
        ret

; real VRAM segment: VA, RA, SEGN; up to 8 bytes per DI window (keeps the
; line interrupts on time), at least 29 T a byte (safe in the active display)
BL_VRAM:
        ld a,(ACTIVE)
        or a
        jr z,BL_V0              ; the pattern cache is loaded by ACTIVATE
        ld a,(VA+1)
        and #FC
        cp #18
        call z,BL_PAT           ; sprite patterns: skip writes that change nothing
BL_V0:        ld hl,(SEGN)
        ld (BVLEFT),hl
        ld hl,(VA)
        ld de,(RA)
        ld a,(OP)
        or a
        jr z,BVW_L
        dec a
        jr z,BVR_L
        ; ---- fill ----
BVF_L:  call BV_CHUNK
        jp z,BL_NEXT
        di
        call BV_ADW
        ld a,(FVAL)
BVF_B:  out (#98),a
        nop
        nop
        nop
        djnz BVF_B
        ei
        call BV_ADV
        jr BVF_L
        ; ---- write ----
BVW_L:  call BV_CHUNK
        jp z,BL_NEXT
        di
        call BV_ADW
BVW_B:  ld a,(de)
        out (#98),a
        inc de
        djnz BVW_B
        ei
        call BV_ADV
        jr BVW_L
        ; ---- read ----
BVR_L:  call BV_CHUNK
        jp z,BL_NEXT
        di
        ld a,l
        out (#99),a
        ld a,h
        out (#99),a
        nop
        nop
BVR_B:  in a,(#98)
        ld (de),a
        inc de
        djnz BVR_B
        ei
        call BV_ADV
        jr BVR_L

; BL_PAT: segment inside #1800-#1BFF. Write: if the data equals the cache the
; VRAM is left alone (BL_PAT drops its return and goes to BL_NEXT); else the
; cache is updated and the transfer goes on. Fill: cache filled too.
BL_PAT: ld a,(OP)
        cp 1
        jr z,BP_NO
        ; forget the ROM source of the slots touched
        ld hl,(VA)
        ld de,(SEGN)
        add hl,de
        dec hl
        call SLOTOF
        ld b,a                  ; last slot
        ld hl,(VA)
        call SLOTOF             ; first slot
BP_I:   push af
        call SRCCLR
        pop af
        cp b
        inc a
        jr c,BP_I
        ld hl,(VA)
        ld a,h
        add a,PCACHE/256-#18
        ld h,a                  ; HL = cache
        ld bc,(SEGN)
        ld a,(OP)
        or a
        jr nz,BP_FILL
        ld de,(RA)
        push hl
        push bc
BP_CMP: ld a,(de)
        cp (hl)
        jr nz,BP_DIFF
        inc de
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,BP_CMP
        pop bc
        pop hl
        pop hl                  ; drop the return into BL_VRAM
        jp BL_NEXT              ; same data: nothing to write
BP_DIFF:
        pop bc
        pop de                  ; DE = cache
        ld hl,(RA)
        ldir
BP_NO:  or a
        ret
BP_FILL:
        ld a,(FVAL)
BP_F:   ld (hl),a
        inc hl
        dec bc
        ld e,a
        ld a,b
        or c
        ld a,e
        jr nz,BP_F
        or a                    ; NC
        ret

; SLOTOF: HL = VRAM #1800-#1BFF -> A = 32-byte slot (0..31)
SLOTOF: ld a,l
        rlca
        rlca
        rlca
        and 7
        ld l,a
        ld a,h
        and 3
        add a,a
        add a,a
        add a,a
        or l
        ret
; SRCCLR: SRCTAB[A] = 0. Keeps BC, DE.
SRCCLR: add a,a
        ld l,a
        ld h,SRCTAB/256
        xor a
        ld (hl),a
        inc l
        ld (hl),a
        ret

; BV_CHUNK: B = C = next chunk (1..8) taken from BVLEFT; Z when nothing left
BV_CHUNK:
        push hl
        ld hl,(BVLEFT)
        ld a,h
        or a
        ld a,8
        jr nz,BC_1
        ld a,l
        or a
        jr z,BC_Z
        cp 8
        jr c,BC_1
        ld a,8
BC_1:   ld c,a
        ld b,0
        or a
        sbc hl,bc
        ld (BVLEFT),hl
        pop hl
        ld b,c
        or c                    ; NZ
        ret
BC_Z:   pop hl
        xor a                   ; Z
        ret

; BV_ADV: HL += C (VRAM address after the chunk)
BV_ADV: ld a,l
        add a,c
        ld l,a
        ret nc
        inc h
        ret

BV_ADW: ld a,l
        out (#99),a
        ld a,h
        or #40
        out (#99),a
        ret

BVLEFT: dw 0

; ---- LDIRVM: HL = RAM, DE = VRAM, BC = count. Keeps HL, DE; BC = 0 ---------
W_LDIRVM:
        ; 32 bytes from ROM to a sprite pattern slot, same source as last time
        ; for that slot: the data is already there
        ld a,(ACTIVE)
        or a
        jp z,WL_GO
        ld a,b
        or a
        jp nz,WL_GO
        ld a,c
        cp 32
        jp nz,WL_GO
        ld a,e
        and 31
        jp nz,WL_GO
        ld a,d
        and #FC
        cp #18
        jp nz,WL_GO
        ld a,h
        cp #C0
        jp nc,WL_GO             ; RAM source: may have changed
        push hl
        push de
        ex de,hl
        call SLOTOF
        add a,a
        ld l,a
        ld h,SRCTAB/256         ; HL = SRCTAB entry
        pop de                  ; DE = VRAM
        pop bc                  ; BC = source
        ld a,(hl)
        cp c
        jr nz,WL_MISS
        inc l
        ld a,(hl)
        dec l
        cp b
        jr nz,WL_MISS
        ld h,b                  ; same source: nothing to do
        ld l,c
        ld bc,0
        xor a
        ret
WL_MISS:
        ld (WLENT),hl
        ld h,b
        ld l,c                  ; HL = source, DE = VRAM (32-byte slot)
        ; direct path: compare with the pattern cache, copy, write 4 x 8 bytes
        push hl
        push de
        ld a,d
        add a,PCACHE/256-#18
        ld d,a                  ; DE = cache
        ld b,32
WM_C:   ld a,(de)
        cp (hl)
        jr nz,WM_D
        inc hl
        inc de
        djnz WM_C
        pop de                  ; same data: nothing to write
        pop hl
        jr WM_SRC
WM_D:   pop de
        pop hl
        push hl
        push de
        ld a,d
        add a,PCACHE/256-#18
        ld d,a
        ld bc,32
        ldir                    ; cache
        pop de
        pop hl
        push hl
        push de
        ld c,4
WM_V:   ld b,8
        di
        ld a,e
        out (#99),a
        ld a,d
        or #40
        out (#99),a
WM_B:   ld a,(hl)               ; 37 T a byte: safe in the active display
        out (#98),a
        inc hl
        djnz WM_B
        ei
        ld a,e
        add a,8
        ld e,a
        dec c
        jr nz,WM_V
        pop de
        pop hl
WM_SRC: push de
        ex de,hl
        ld hl,(WLENT)           ; (BL_PAT cleared it) remember the source
        ld (hl),e
        inc l
        ld (hl),d
        ex de,hl
        pop de
        ld bc,0
        xor a
        ret
WLENT:  dw 0
WL_GO:  push hl
        push de
        ld (RA),hl
        ld (VA),de
        ld (CNT),bc
        xor a
BLK_GO: ld (OP),a
        call BLOCK
        pop de
        pop hl
        ld bc,0
        xor a
        ret

; ---- LDIRMV: HL = VRAM, DE = RAM, BC = count ---------------------------------
W_LDIRMV:
        push hl
        push de
        ld (VA),hl
        ld (RA),de
        ld (CNT),bc
        ld a,1
        jr BLK_GO

; ---- FILVRM: HL = VRAM, BC = count, A = value --------------------------------
W_FILVRM:
        push hl
        push de
        ld (VA),hl
        ld (CNT),bc
        ld (FVAL),a
        ld a,2
        jr BLK_GO

; ---- WRTVDP: C = register, B = value ------------------------------------------
W_WRTVDP:
        push hl
        push de
        push bc
        ld a,c
        and 7
        ld hl,#F3DF             ; RG0SAV..RG7SAV
        add a,l
        ld l,a
        ld (hl),b               ; like the BIOS
        ld a,c
        or a
        jr nz,WV_5
        ; R#0: GRAPHIC 2 -> GRAPHIC 3 with line interrupts
        ld a,b
        and #0E
        cp #02
        jr nz,WV_OUT
        ld a,(ACTIVE)
        or a
        call z,ACTIVATE
        ld a,b
        and #F1
        or #14
        ld b,a
        jr WV_OUT
WV_5:   cp 1
        jr nz,WV_6
        ; R#1: the game turns the VBlank interrupt off on the title screen (it
        ; writes VRAM itself there). Our uploads need it, so keep IE0 on and
        ; only skip the game's handler while it wants interrupts off.
        ld a,b
        and #20
        ld (GIE),a
        set 5,b
        ld (hl),b               ; RG1SAV too, for ENASCR / DISSCR
        jr WV_OUT
WV_6:   cp 5
        jr nz,WV_OUT
        ld b,#3F                ; our mode-2 tables: colours #1C00, SAT #1E00
WV_OUT: ld a,b
        di
        out (#99),a
        ld a,c
        or #80
        out (#99),a
        ei
        pop bc
        pop de
        pop hl
        ret

; ---- STOP-key flicker routine: never needed in sprite mode 2 ----------------
W_FLICK:
        xor a
        ret

; =============================================================================
; ACTIVATE: first R#0 write. Sets the sprite tables for mode 2.
; =============================================================================
ACTIVATE:
        push bc
        di
        ; R#11 = 0
        xor a
        out (#99),a
        ld a,#80+11
        out (#99),a
        ; mask patterns at #1E80 (full), #1EA0 (top half), #1EC0 (bottom half),
        ; as 12 runs of 8 bytes, MSB of DE first: 1 solid, 0 transparent.
        ; 96 bytes from one loop, which is 12 bytes cheaper than three.
        ld hl,#1E80
        call VSETW
        ld de,#FA50             ; 1111 1111 . 1111 0000 . 0000 1111 by halves
        ld c,12
AC_2:   ld b,8
        sla e
        rl d
        sbc a,a                 ; carry -> #FF, else #00
AC_3:   out (#98),a
        nop
        djnz AC_3
        dec c
        jr nz,AC_2
        ; colour table #1C00: masks black (left with EC), game slots 0
        ld hl,#1C00
        call VSETW
        ld de,CCACHE
        ld c,32
AC_5:   ld a,32
        sub c                   ; slot
        cp NMASK
        ld a,0
        jr nc,AC_6
        ld a,32
        sub c
        rrca                    ; odd slot -> carry
        ld a,#01
        jr c,AC_6
        ld a,#81
AC_6:   ld (de),a
        inc de
        ld b,16
AC_7:   out (#98),a
        nop
        djnz AC_7
        dec c
        jr nz,AC_5
        ; terminate the attribute table
        ld hl,#1E00
        call VSETW
        ld a,216
        out (#98),a
        ; everything dirty
        ld hl,DIRTY
        ld b,24
AC_8:   ld (hl),1
        inc hl
        djnz AC_8
        ld (ANYD),a
        ; R#18 base, frame pacing
        ld a,(RG18SA)
        and #F0
        ld (R18B),a
        ld a,(RG9SAV)
        and 2                   ; PAL: 50 Hz
        jr z,AC_10
        ld hl,#0239
        ld (PERIOD),hl
        ld hl,#039A             ; 8 px / 2.22 frames
        ld (VB),hl
        ld (VE),hl
AC_10:
        ; sprite pattern cache from VRAM
        ld hl,#1800
        ld a,l
        out (#99),a
        ld a,h
        out (#99),a
        ld hl,PCACHE
        ld bc,#0098
        inir
        inir
        inir
        inir
        ; BANDY: band of a sprite from its Y (centre line Y+9)
        ld hl,BANDY
BY_L:   ld a,l
        cp 191
        jr c,BY_V
        cp 241
        jr nc,BY_V
        xor a                   ; below the screen: hidden
        jr BY_W
BY_V:   ld b,0
        cp 241
        jr nc,BY_B              ; partly above the top: sky
        add a,9
        cp 80
        jr c,BY_B
        inc b
        cp 104
        jr c,BY_B
        inc b
        cp 120
        jr c,BY_B
        inc b
        cp 128
        jr c,BY_B
        inc b
BY_B:   ld a,b
        add a,NQTAB & 255
BY_W:   ld (hl),a
        inc l
        jr nz,BY_L
        ; SPL2 / SPLK: sprites (top line Y+1) that cross a band split
        ld hl,SPL2
SP_L:   xor a
        ld (hl),a
        inc h
        ld (hl),a
        dec h
        ld a,l
        cp 191
        jr nc,SP_N              ; hidden, or partly above the top (sky only)
        inc a
        ld b,a                  ; top line
        ld c,1
        ld d,80
        call SP_T
        inc c
        ld d,104
        call SP_T
        inc c
        ld d,120
        call SP_T
SP_N:   inc l
        jr nz,SP_L
        ld a,#FF
        ld (BANDY+208),a        ; Y = 208 ends the table
        ld hl,CCUT
        ld b,32
SP_C:   ld (hl),0
        inc l
        djnz SP_C
        ld a,255
        ld (MSTATE),a
        ld a,1
        ld (ACTIVE),a
        ; interrupt mode 2: straight into IM2ISR, without the BIOS handler
        ; (it saves every register and scans the keyboard on each of the five
        ; interrupts a frame; the game reads the keyboard itself). The vector
        ; table is 257 x #CF, so any byte on the bus gives #CFCF.
        ld hl,VECT
        ld b,0
AC_V:   ld (hl),VECT/256+1
        inc hl
        djnz AC_V
        ld (hl),VECT/256+1
        ld a,#C3
        ld (VJP),a
        ld hl,IM2ISR
        ld (VJP+1),hl
        ld a,VECT/256
        ld i,a
        im 2
        ld (IM2ON),a
        ei
        pop bc
        ret


VSETW:  ld a,l
        out (#99),a
        ld a,h
        and #3F
        or #40
        out (#99),a
        ret

; =============================================================================
; W_SCROLL: replaces "call S4AC6" in the game loop and on the title screen.
; Runs the step on the shadow and queues it for the next VBlank.
; =============================================================================
W_SCROLL:
        ld a,(ACTIVE)
        or a
        jp z,S4AC6
        ; wait while the last step is not shown yet, or while the ground has
        ; not reached q >= +1 (a step then drops q by 8, to -7 at least)
        ld de,12000             ; timeout, about 10 frames
        ; only the game's main loop (S4EED called from #40EB) is paced: its
        ; padding delay is removed. Title, take-off etc. keep their own timing.
        ld hl,2
        add hl,sp
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ld bc,-#40EE
        add hl,bc
        ld a,h
        or l
        ld (PACED),a            ; 0 = paced
SC_W:   ld a,(COMMIT)
        or a
        jr nz,SC_D
        ld a,(PACED)
        or a
        jr nz,SC_Q
        ; the original's cadence (its own delays are removed)
        ld a,(FC)
        ld h,a
        ld l,0
        ld bc,(NEXTT)
        or a
        sbc hl,bc               ; now - due, 8.8 frames
        jp m,SC_D
SC_Q:   ld a,(SCROLLING)
        or a
        jr z,SC_OK
        push hl
        ld hl,(QG)              ; q at the next VBlank, before the step drops
        ld bc,(VE)              ; it by 8, must be >= +1
        add hl,bc
        ld a,h
        pop hl
        dec a
        jp m,SC_D
SC_OK:  ld a,(PACED)
        or a
        jr nz,SC_GO
        ; next due time; no catching up after a long delay
        ld bc,(PERIOD)
        or a
        sbc hl,bc               ; late by less than two periods: catch up
        jp m,SC_N               ; (a heavy step), else start the count again
        or a
        sbc hl,bc
        jp m,SC_N
        ld a,(FC)
        ld h,a
        ld l,0
        ld (NEXTT),hl
SC_N:   ld hl,(NEXTT)
        add hl,bc
        ld (NEXTT),hl
        jr SC_GO
SC_D:   dec de
        ld a,d
        or e
        jr nz,SC_W
SC_GO:  ld a,1
        ld (HOLD),a
        call S4AC6
        ld b,1                  ; ground always steps
        ld a,(#E026)
        and 1
        jr z,SC_S
        set 1,b                 ; trees stepped (E026 odd after the call)
        ld a,(#E27A)
        or a
        jr z,SC_S
        ld a,(#E027)
        and 1
        jr z,SC_S
        set 2,b                 ; mountains stepped
SC_S:   ld a,b
        ld (STEPS),a
        ld a,1
        ld (COMMIT),a
        xor a
        ld (HOLD),a
        ret

; =============================================================================
; W_DELAY: the game's busy wait (DELAY_HL: HL x 26 T, HL = 0 is 65536).
; The interrupt work of the MSX2 engine takes about a fifth of the CPU, so on
; MSX2 the count is cut to 11/16 to keep the original's real-time length.
; =============================================================================
W_DELAY:
        ld a,(ACTIVE)
        or a
        jr z,WD_L
        ld a,h
        or a
        jr nz,WD_1
        ld a,l
        or a
        jr z,WD_0               ; HL = 0: 65536
        cp 16
        jr nc,WD_1
        ld l,h                  ; HL < 16 (the per-slot padding, now 1): the
        xor a                   ; call itself takes longer than the original;
        ret                     ; exit like it (HL = 0, A = 0, Z)
WD_0:
        ld hl,#C800             ; 65536 * 25/32
        jr WD_L
WD_1:   push de
        ld d,h
        ld e,l
        srl d
        rr e
        srl d
        rr e
        srl d
        rr e                    ; HL/8
        or a
        sbc hl,de
        srl d
        rr e                    ; HL/16
        or a
        sbc hl,de
        srl d
        rr e                    ; HL/32
        or a
        sbc hl,de               ; HL * 25/32 (calibrated: title 50 steps/s)
        pop de
        ld a,h
        or l
        jr nz,WD_L
        inc hl
WD_L:   dec hl
        ld a,h
        or l
        jr nz,WD_L
        ret

; =============================================================================
; W_SHROW: replaces S4B89 (shift a name table row right by one character).
; HL = row in VRAM (#3800-#3AFF). Done directly on the shadow. Leaves the row
; in #E002 and HL, DE, BC, A like the original (LDIRMV, LDIRVM).
; =============================================================================
W_SHROW:
        ld a,(ACTIVE)
        or a
        jr nz,SR_GO
        ld de,#E002             ; original code
        jp S4B8C
SR_GO:  push hl                 ; VRAM row
        ld a,h
        add a,(NTS/256)-#38
        ld h,a                  ; shadow row (#E002 is only scratch for the
        ld de,31                ; game: rewritten before any other read)
        add hl,de
        ld d,h
        ld e,l
        dec hl
        ld bc,31
        lddr
        pop hl
        push hl
        call MARKROW
        pop de
        inc de
        ld hl,#E002
        ld bc,0
        xor a
        ret

; =============================================================================
; ISR, from H.KEYI. The BIOS has saved every register.
; =============================================================================
ISR:
        ld a,(IM2ON)
        or a
        ret nz                  ; IM2: only an unknown source comes this way
        ld a,1
        out (#99),a
        ld a,#8F
        out (#99),a
        in a,(#99)              ; S#1, clears FH
        ld b,a
        xor a
        out (#99),a
        ld a,#8F
        out (#99),a             ; R#15 = 0 for the BIOS
        bit 0,b
        jp nz,LINEIRQ
        ld a,(ACTIVE)
        or a
        jr z,GCHAIN
        ; The game's music handler (CHAIN) calls WRTPSG, which does EI while
        ; the VBlank flag is still set (the BIOS reads S#0 after H.KEYI): the
        ; interrupt comes straight back. Do the VBlank work only once.
ISR_VB: ld a,(INVB)
        or a
        ret nz
        inc a
        ld (INVB),a

        ; ---------------- VBlank: uploads first ----------------
        ld hl,FC
        inc (hl)
        ld a,(R18V)             ; sky band from line 0
        out (#99),a
        ld a,#80+18
        out (#99),a
        ld a,IRQ1
        out (#99),a
        ld a,#80+19
        out (#99),a
        xor a
        ld (SPLIT),a
        ld hl,IDLE
        inc (hl)
        jr nz,VB_I
        dec (hl)
VB_I:   ld a,(HOLD)
        or a
        jr nz,VB_PH
        ld a,(ANYD)
        or a
        call nz,UPROWS
        ld a,(COMMIT)
        or a
        call nz,DOCOMMIT
VB_PH:  ld a,(IDLE)
        cp IDLEF
        jr c,VB_P2
        xor a
        ld (SCROLLING),a
VB_P2:  call PHASES
        call BUILDSAT
        call GCHAIN
        xor a
        ld (INVB),a
        ret

; the game's interrupt handler, only while its own R#1 has IE0 on
GCHAIN: ld a,(GIE)
        or a
        ret z
        jp CHAIN

; UPROWS: upload dirty name table rows
UPROWS: xor a
        ld (ANYD),a
        ld hl,DIRTY
        ld c,0
UR_L:   ld a,(hl)
        or a
        jr z,UR_N
        ld (hl),0
        push hl
        push bc
        ld h,0
        ld l,c
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,l
        out (#99),a
        ld a,h
        add a,#38+#40
        out (#99),a
        ld a,h
        add a,NTS/256
        ld h,a
        ld a,32
        call OUTJ
        pop bc
        pop hl
UR_N:   inc hl
        inc c
        ld a,c
        cp 24
        jr nz,UR_L
        ret

; DOCOMMIT: the step queued by W_SCROLL is on screen from this frame.
; Each stepped layer drops q by 8. The ground speed follows the game with a
; PI loop on the q found when the step arrives (target QTARGET).
DOCOMMIT:
        xor a
        ld (COMMIT),a
        ld (IDLE),a
        ld a,(SCROLLING)
        or a
        jr nz,DC_1
        ld h,a                  ; starting from rest: q = 0
        ld l,a
        ld (QG),hl
        inc a
        ld (SCROLLING),a
        ld hl,(VB)
        ld (VE),hl
        jr DC_2                 ; no speed estimate on the first step
DC_1:   ld hl,(QG)
        ld de,-QTARGET
        add hl,de               ; e = q - target
        push hl
        ld b,6
        call ASRHL              ; e / 64
        ex de,hl
        ld hl,(VB)
        or a
        sbc hl,de
        call CLAMPV
        ld (VB),hl
        pop de
        push hl
        ex de,hl
        ; e / 32, not e / 16: with the stronger gain the camera chased every
        ; wobble of the game loop (its period goes from 2.1 frames with the
        ; screen empty to 3.4 with a formation on it) and the ground visibly
        ; sped up and slowed down. Measured over 600 frames of stage 1:
        ; speed spread 2.05 -> 0.91 px/frame, std dev 0.553 -> 0.166, with no
        ; extra clamping of q. The slack in q (-7..+8) absorbs the difference.
        ld b,5
        call ASRHL              ; e / 32
        ex de,hl
        pop hl
        or a
        sbc hl,de
        call CLAMPV
        ; A whole number of pixels a frame is what the eye reads as smooth:
        ; a VE of 2.95 makes the ground alternate 2 and 3 px and the change
        ; of step is what shows, not the speed. The game asks for 8 px every
        ; 2.668 frames = 2.998 px, so the PI already sits beside a whole
        ; pixel; snapping onto it costs almost nothing, and what it does cost
        ; goes into q, which the PI takes back out at the next step.
        ; Measured over 1700 frames of stage 1 at the game's own speed:
        ;   frames that move a whole 3 px      96% -> 98%
        ;   step changes size                   7% ->  4%
        ;   slow wobble (sd of the speed over
        ;   10 frames, px)                   0.088 -> 0.056
        ; The band is narrow on purpose. A wide one (120/256) buys another
        ; two points of step changes and costs the wobble: 0.103 here and
        ; 0.227 in the fast stretch, where the game asks for 6.64 px a frame.
        ; No whole number can show 6.64, and forcing one onto it only makes
        ; the ground run in bursts of 7 and bursts of 6 - which is the very
        ; speeding up and slowing down this loop exists to stop. At 32/256
        ; the snap only fires where it is almost free, and the fast stretch
        ; measures the same as with no snap at all.
        ld a,l
        cp VSNAP+1
        jr c,DC_SD              ; fraction <= VSNAP: down to H.00
        cp 256-VSNAP
        jr c,DC_SX              ; in between: leave it alone
        inc h                   ; fraction >= 256-VSNAP: up to (H+1).00
DC_SD:  ld l,0
DC_SX:  ld (VE),hl
DC_2:   ld hl,(QG)
        ld de,-#0800
        add hl,de
        ld (QG),hl
        ld a,(STEPS)
        ld b,a
        xor a
        bit 1,b
        jr nz,DC_4
        inc a
DC_4:   ld (PT),a               ; 1 if the ground stepped without the trees
        bit 1,b
        ret z
        xor a
        bit 2,b
        jr nz,DC_5
        inc a
DC_5:   ld (PM),a
        ret

; ASRHL: HL >>= B, arithmetic
ASRHL:  sra h
        rr l
        djnz ASRHL
        ret

; CLAMPV: HL into VMIN..VMAX (HL is a small signed value)
CLAMPV: bit 7,h
        jr nz,CV_LO
        ld de,VMIN
        push hl
        or a
        sbc hl,de
        pop hl
        jr c,CV_LO
        ld de,VMAX+1
        push hl
        or a
        sbc hl,de
        pop hl
        ret c
        ld hl,VMAX
        ret
CV_LO:  ld hl,VMIN
        ret

; PHASES: q per band (QTAB) and R#18 per band (R18V)
;   ground    q_g = QG, advancing VE a frame, at most +8.0
;   trees     (QG + 8*PT)/2 - 2   (half speed, locked to the ground)
;   mountains (trees + 8*PM)/2 - 1, frozen while #E27A = 0 (game stops them)
PHASES:
        ld a,(SCROLLING)
        or a
        jr nz,PH_ON
        ld hl,QTAB
        ld b,6
PH_Z:   ld (hl),0
        inc hl
        djnz PH_Z
        jr PH_R18
PH_ON:  ld a,1
        ld (QTAB+0),a           ; sky: q = +1
        xor a
        ld (QTAB+4),a           ; hud
        ld hl,(QG)
        ld de,(VE)
        add hl,de
        ld de,#0800
        push hl
        or a
        sbc hl,de
        pop hl
        jp m,PH_0
        ex de,hl                ; the game is late: hold at +8
PH_0:   ld de,-#0700
        push hl
        or a
        sbc hl,de
        pop hl
        jp p,PH_1
        ex de,hl                ; the step came early: not below -7
PH_1:   ld (QG),hl
        ld a,h
        ld (QTAB+3),a
        ld a,(PT)
        or a
        jr z,PH_2
        ld de,#0800
        add hl,de
PH_2:   sra h
        rr l
        ld de,-#0200
        add hl,de
        ld a,h
        ld (QTAB+2),a
        ld a,(#E27A)
        or a
        jr z,PH_R18
        ld a,(PM)
        or a
        jr z,PH_3
        ld de,#0800
        add hl,de
PH_3:   sra h
        rr l
        ld de,-#0100
        add hl,de
        ld a,h
        ld (QTAB+1),a
PH_R18: ld hl,QTAB
        ld de,R18V
        ld a,(R18B)
        ld c,a
        ld b,6
PH_L:   xor a
        sub (hl)
        set 3,l
        ld (hl),a               ; NQTAB
        res 3,l
        and #0F
        or c
        ld (de),a
        inc hl
        inc de
        djnz PH_L
        ret


; SP_T: B = top line, D = split line, C = band below it. Sets SPL2/SPLK[L]
; when the 16 lines B..B+15 cross the split.
SP_T:   ld a,d
        sub b
        ret c
        ret z
        cp 16
        ret nc                  ; A = k lines above the split
        ld e,c                  ; lower band
        cp 9
        jr nc,SP_T1             ; centre (top+8) above: main part is the upper
        dec e                   ; main part lower: copy in the upper band
        or #10                  ; main shows the lines from k on
SP_T1:  inc h
        ld (hl),a               ; SPLK: main cut
        dec h
        ld a,e
        add a,NQTAB & 255
        ld (hl),a               ; SPL2: band of the copy
        ret

; =============================================================================
; BUILDSAT: mode-2 attribute table built in RAM (OSAT) and sent to #1E00 with
; an unrolled OUTI chain. Slots 0-17 are the edge masks (fixed; Y = 212 hides
; them while not scrolling), game sprites from slot 18. Colours are compared
; with CCACHE as they are built; changed slots go to a queue and only those
; 16-byte colour rows are written.
; =============================================================================
BUILDSAT:
        ld a,(SCROLLING)
        ld hl,MSTATE
        cp (hl)
        call nz,MASKY
        ; ---- mask X: left 24-q (EC), right 248-q -------------------------
        ; sky rows (slots 0-9) only when the sky phase changed; they are then
        ; uploaded too (UPFROM = 0), else the upload starts at slot 10
        ld a,(NQTAB)
        ld hl,SKYP
        cp (hl)
        jr z,BS_NS
        ld (hl),a
        xor a
        ld (UPFROM),a
        ld a,(hl)
        add a,24
        ld b,5
        ld hl,OSAT+1
BS_MK:  ld (hl),a
        set 2,l
        add a,224
        ld (hl),a
        sub 224
        res 2,l
        ld c,a
        ld a,l
        add a,8
        ld l,a
        ld a,c
        djnz BS_MK
BS_NS:  ld a,(NQTAB+1)          ; mountains: rows 80-95, 96-103
        add a,24
        ld (OSAT+41),a
        ld (OSAT+49),a
        add a,224
        ld (OSAT+45),a
        ld (OSAT+53),a
        ld a,(NQTAB+2)          ; trees
        add a,24
        ld (OSAT+57),a
        add a,224
        ld (OSAT+61),a
        ld a,(NQTAB+3)          ; ground
        add a,24
        ld (OSAT+65),a
        add a,224
        ld (OSAT+69),a
        ; ---- game sprites -------------------------------------------------
        ld a,NEWC & 255
        ld (CQP),a
        ; same as last frame? (no SAT write, no q change in a band in use)
        ld a,(SDIRTY)
        or a
        jr nz,BS_DTY
        ld hl,QTAB
        ld de,USEDB+(NQTAB & 255)
        ld b,6
BS_CK:  ld a,(de)
        or a
        jr z,BS_CK1
        set 4,l
        ld a,(hl)               ; QPREV (QTAB+16)
        res 4,l
        cp (hl)
        jp nz,BS_QK             ; only the phases moved: X update
BS_CK1: inc l
        inc e
        djnz BS_CK
        ld a,(OSEND)
        ld e,a
        jp BS_UP
BS_DTY: ld a,(LASTF)            ; the game wrote its table: full build at
        or a                    ; most every other frame, X update between
        jp nz,BS_QK
BS_FULL:
        ld a,1
        ld (LASTF),a
        xor a
        ld (SDIRTY),a
        ld hl,USEDB+(NQTAB & 255)
        ld b,6
BS_U0:  ld (hl),a
        inc l
        djnz BS_U0
        ld hl,QTAB
        ld de,QPREV
        ld bc,5
        ldir
        ld hl,CAND
        ld (CANDP),hl
        ld hl,SATS
        ld de,OSAT+4*NMASK
        ld c,(CCACHE & 255)+NMASK
        ; pass 1: the game's sprites in its order. One across a band split is
        ; coloured only on the lines of its own band; the other part becomes
        ; a copy in pass 2, in the slots left over.
BS_GL:  ld a,(hl)               ; Y
        ld (BS_BY+1),a
BS_BY:  ld a,(BANDY)            ; NQTAB entry of the band, 0 hidden, #FF end
        or a
        jr z,BS_NXT
        inc a
        jp z,BS_P2              ; Y = 208: end of the table
        dec a
        ld (BS_1+1),a
        ld a,(BS_BY+1)
        ld (BS_SP+1),a
        ld (BS_K+1),a
BS_SP:  ld a,(SPL2)             ; band of the other part, 0 = no split
        ld (BS_CB+1),a
        or a
        jr z,BS_C0
        ; Two entries are only worth a slot while the two bands sit at a
        ; different q: each half carries -q for its own band, to undo the
        ; R#18 its line interrupt gives it. When the phases meet, both
        ; halves want the same X and one entry draws the whole sprite.
        ; 13% of the splits, measured over 1800 frames, and a slot the
        ; 8-sprites-a-line limit then does not spend.
        push hl
        ld l,a
        ld h,NQTAB / 256
        ld a,(hl)               ; -q of the other band
        ld hl,(BS_1)            ; L = the opcode, H = the main band
        ld l,h
        ld h,NQTAB / 256
        cp (hl)
        pop hl
        jr nz,BS_K
        xor a
        ld (BS_CB+1),a
        jr BS_C0
BS_K:   ld a,(SPLK)             ; cut of the main part
BS_C0:  ld (GCUT),a
        ld a,c
        ld (BS_SL+1),a
BS_1:   ld a,0
        call EMIT
BS_SL:  ld a,0                  ; slot before EMIT
        cp c
        jr z,BS_NXT             ; off screen
BS_CB:  ld a,0
        or a
        jr z,BS_CHK
        ; remember: SATS entry, band of the other part, main slot
        push hl
        ld b,l
        ld hl,(CANDP)
        ld (hl),b
        inc l
        ld (hl),a
        inc l
        dec c
        ld (hl),c
        inc c
        inc l
        ld (CANDP),hl
        pop hl
BS_CHK: ld a,c
        cp (CCACHE & 255)+32
        jr z,BS_P2
BS_NXT: ld a,l
        add a,4
        ld l,a
        jp p,BS_GL
        ; pass 2: copies for the other part of split sprites
BS_P2:  ld hl,CAND
BS_PL:  ld (CPTR),hl
        ld a,(CANDP)
        cp l
        jp z,BS_END
        ld b,(hl)               ; SATS entry
        inc l
        ld a,(hl)
        ld (BS_OB+1),a          ; band of the other part
        inc l
        ld a,(hl)               ; main slot
        ld l,a
        ld h,CCUT / 256
        ld a,c
        cp (CCACHE & 255)+32
        jr z,BS_FX
        ld a,(hl)
        xor #10                 ; the other part's lines
        ld (GCUT),a
        ld l,b
        ld h,SATS / 256
BS_OB:  ld a,0
        call EMIT
        jr BS_PN
BS_FX:  ld (hl),0               ; no slot left: the main part gets all its
        ld b,l                  ; lines back
        ld a,(CQP)
        ld l,a
        ld h,NEWC / 256
        ld (hl),b
        inc a
        ld (CQP),a
BS_PN:  ld hl,(CPTR)
        inc l
        inc l
        inc l
        jr BS_PL

; EMIT: one mode-2 entry for the SATS entry at HL, band A (NQTAB entry),
; colour-row cut GCUT. DE = OSAT entry, C = CCACHE index of the slot; both
; advance unless the sprite is off screen. HL is kept.
EMIT:   ld (EM_U+1),a
        ld (EM_Q+1),a
        ld (EMB),a
EM_U:   ld (USEDB),a            ; low byte self-modified: band in use
EM_Q:   ld a,(NQTAB)
        ld b,a                  ; -q
        push hl
        ld a,(hl)
        ld (de),a               ; Y
        inc l
        ld a,(hl)               ; X
        ld (EMX),a
        inc l
        inc l
        bit 7,(hl)              ; game's own EC
        jr nz,EM_GEC
        add a,b                 ; X - q
        bit 7,b
        jr z,EM_PQ
        jr c,EM_X0              ; q = +1 and X >= 1
        add a,32                ; X = 0, q = +1: -1 -> 31 with EC
        jr EM_EC
EM_PQ:  jr c,EM_OFF             ; beyond 255: under the right mask
EM_X0:  ld b,0
EM_XW:  inc e
        ld (de),a               ; X
        inc e
        dec l
        ld a,(hl)               ; pattern
        ld (de),a
        inc e
        ld (de),a
        inc e
        inc l
        ld a,(hl)               ; colour
        and #0F
        or b
        ld l,c
        ld h,CCACHE / 256
        cp (hl)
        jr nz,EM_NEW
        ld b,a
        ld h,CCUT / 256
        ld a,(GCUT)
        cp (hl)
        jr z,EM_SAME
        ld a,b
        ld h,CCACHE / 256
EM_NEW: ld (hl),a               ; new colour or cut: queue the slot
        ld h,CCUT / 256
        ld a,(GCUT)
        ld (hl),a
        ld a,(CQP)
        ld l,a
        ld h,NEWC / 256
        ld (hl),c
        inc a
        ld (CQP),a
EM_SAME:
        ld l,c
        ld h,XLB / 256
        ld a,(EMB)
        ld (hl),a
        dec h
        ld a,(EMX)
        ld (hl),a               ; for the X-only update (BS_QK)
        inc c
EM_OFF: pop hl
        ret
EM_EC:  push af
        xor a
        ld (EMB),a              ; EC entries: full build only
        pop af
        ld b,#80
        jr EM_XW
EM_GEC: ; the game shifted it 32 px left: screen x = X - 32
        push af
        xor a
        ld (EMB),a              ; full build only
        pop af
        add a,b
        bit 7,b
        jr nz,EM_GN
        jr nc,EM_GE             ; still left of 32: keep EC
        add a,224               ; X - 32 - q without EC
        jr EM_X0
EM_GN:  jr nc,EM_OFF            ; X = 0, q = +1: fully off screen
EM_GE:  ld b,#80
        jr EM_XW

; BS_QK: X-only update of the game entries from the last full build (the
; phases moved, the game's table did not, or a full build was done last
; frame). Anything not simple (EC, wrap) falls back to a full build.
BS_QK:  ld a,(QEND)
        ld (BS_QE+1),a
        ld c,(CCACHE & 255)+NMASK
        ld de,OSAT+4*NMASK+1
BS_QL:  ld a,c
BS_QE:  cp 0
        jr z,BS_QD
        ld l,c
        ld h,XLB / 256
        ld a,(hl)
        or a
        jp z,BS_FULL
        ld (BS_QQ+1),a
BS_QQ:  ld a,(NQTAB)
        ld b,a                  ; -q
        dec h
        ld a,(hl)               ; X
        add a,b
        jr c,BS_Q1
        bit 7,b
        jp nz,BS_FULL           ; wraps left: EC needed
        jr BS_Q2
BS_Q1:  bit 7,b
        jp z,BS_FULL            ; beyond 255
BS_Q2:  ld (de),a
        ld a,e
        add a,4
        ld e,a
        inc c
        jr BS_QL
BS_QD:  xor a
        ld (LASTF),a
        ld hl,QTAB
        ld de,QPREV
        ld bc,5
        ldir
        ld a,(OSEND)
        ld e,a
        jp BS_UP

BS_END: ld a,c
        ld (QEND),a
        cp (CCACHE & 255)+32
        jr z,BS_E2
        ld a,216
        ld (de),a
        inc e
BS_E2:  ld a,e
        ld (OSEND),a
BS_UP:  ld a,(UPFROM)
        ld l,a
        out (#99),a
        ld a,#1E+#40
        out (#99),a
        ld a,e                  ; bytes (OSAT is page aligned)
        sub l
        ld h,OSAT / 256
        call OUTJ
        ld a,40
        ld (UPFROM),a
        ; ---- changed colours ----------------------------------------------
        ld a,(CQP)
        cp NEWC & 255
        ret z
        ld l,NEWC & 255
BS_CQ:  ld h,NEWC / 256
        ld c,(hl)               ; CCACHE index of the slot
        push hl
        ld l,c
        ld d,(hl)               ; colour
        ld a,c
        sub CCACHE & 255        ; slot
        rlca
        rlca
        rlca
        rlca
        ld l,a
        and #0F
        add a,#1C+#40
        ld h,a
        ld a,l
        and #F0
        out (#99),a
        ld a,h
        out (#99),a
        ld l,c
        ld h,CCUT / 256
        ld e,(hl)               ; cut: 0, k (top part), k+16 (bottom part)
        ld a,e
        and #0F
        jr z,BS_CA
        ld b,a                  ; k lines above the split
        ld a,16
        sub b
        ld h,a                  ; 16-k below
        bit 4,e
        ld a,d
        jr z,BS_C1
        xor a
BS_C1:  out (#98),a
        djnz BS_C1
        ld b,h
        bit 4,e
        ld a,d
        jr nz,BS_C2
        xor a
BS_C2:  out (#98),a
        djnz BS_C2
        jr BS_CE
BS_CA:  ld a,d
        ld b,12
BS_CO:  out (#98),a
        djnz BS_CO
        ; the last 4 lines get the darker twin of the colour: sprite mode 2
        ; gives a colour per line for free and the game only ever used one.
        ; CCACHE holds colour | EC, so bit 7 has to survive.
        ld a,d
        and #0F
        ld l,a
        ld h,0
        ld bc,CDARK
        add hl,bc
        ld a,d
        and #80                 ; early clock
        or (hl)
        ld b,4
BS_CS:  out (#98),a
        djnz BS_CS
BS_CE:  pop hl
        inc l
        ld a,(CQP)
        cp l
        jr nz,BS_CQ
        ret

; OUTJ: OUTI A bytes (1..129) from HL to port #98. Changes BC, DE, HL.
OUTJ:   push hl
        ld l,a
        ld h,0
        add hl,hl
        ex de,hl
        ld hl,OUTEND
        or a
        sbc hl,de
        ex (sp),hl              ; return into the chain, HL = source
        ld c,#98
        ret
OUTCH:
        rept 129
        outi
        endm
OUTEND: ret

; MASKY: A = SCROLLING, HL = MSTATE. Mask Y (or 212 = hidden) and patterns.
MASKY:  ld (hl),a
        ld c,a
        xor a
        ld (UPFROM),a
        ld hl,MASKYP
        ld de,OSAT
        ld b,NMASK/2
MY_L:   ld a,(hl)               ; Y
        inc hl
        bit 0,c
        jr nz,MY_1
        ld a,212                ; below the screen: hidden, not a terminator
MY_1:   ld (de),a               ; left Y   (+0)
        set 2,e
        ld (de),a               ; right Y  (+4)
        inc e
        inc e
        ld a,(hl)
        inc hl
        ld (de),a               ; right pattern (+6)
        inc e
        ld (de),a               ; (+7)
        res 2,e
        ld (de),a               ; (+3)
        dec e
        ld (de),a               ; left pattern (+2)
        ld a,e
        add a,6
        ld e,a
        djnz MY_L
        ret

CQP:    db 0
SKYP:   db 255              ; sky -q of the mask X in OSAT
UPFROM: db 0                ; first OSAT byte to upload (0, or 40: slot 10)
GCUT:   db 0
EMB:    db 0
EMX:    db 0
QEND:   db (CCACHE & 255)+NMASK
LASTF:  db 0
CANDP:  dw 0
CPTR:   dw 0
MSTATE: db 255
SDIRTY: db 1
OSEND:  db 0
QPREV   equ QTAB+16             ; q per band at the last full build (5)

; (the NQTAB entry of each mask row is not a table: BUILDSAT writes the five
;  sky rows in a loop and the four below them one by one.)
; masks: Y (line - 1), pattern
MASKYP:
        db 255,MASKPAT          ; lines   0- 15
        db 15,MASKPAT           ;        16- 31
        db 31,MASKPAT           ;        32- 47
        db 47,MASKPAT           ;        48- 63
        db 63,MASKPAT           ;        64- 79
        ; the mountains are 24 lines, so two rows of masks cover them with 8
        ; lines to spare, and those 8 lines cost two sprites wherever they
        ; land: the hardware counts a sprite on every one of its 16 lines,
        ; transparent or not. They used to land on 104-111, over the trees,
        ; which is where the game puts its own sprites: 84% of every sprite
        ; the VDP dropped was dropped there. Sent up to 72-79 instead, the
        ; emptiest strip of the screen (0.30 game sprites a line against
        ; 1.08), which needs a mask solid in its BOTTOM half.
        db 71,HALFBOT           ;        80- 87 mountains (row spans 72-87)
        db 87,MASKPAT           ;        88-103 mountains
        db 103,MASKPAT          ;       104-119 trees
        db 119,HALFPAT          ;       120-127 ground


; =============================================================================
; Line interrupts: R#18 per band. FH of line n, then write: new value from n+2.
; =============================================================================
LINEIRQ:
        ld a,(ACTIVE)
        or a
        ret z
        ld hl,SPLIT
        inc (hl)
        ld a,(hl)
        dec a
        jr z,LI_1
        dec a
        jr z,LI_2
        dec a
        jr z,LI_3
        dec a
        jr z,LI_4
        ret
LI_1:   ld e,78
        ld a,(R18V+1)
        call SPLITAT
        ld a,99
        jr SETR19
LI_2:   ld e,102
        ld a,(R18V+2)
        call SPLITAT
        ld a,115
        jr SETR19
LI_3:   ld e,118
        ld a,(R18V+3)
        call SPLITAT
        ld a,123
        jr SETR19
LI_4:   ld e,126
        ld a,(R18V+4)
        call SPLITAT
        ld a,IRQ1
SETR19: out (#99),a
        ld a,#80+19
        out (#99),a
        ret

; SPLITAT: E = line to wait for (FH), A = value for R#18
SPLITAT:
        ld d,a
        ld a,e
        out (#99),a
        ld a,#80+19
        out (#99),a
        ld a,1
        out (#99),a
        ld a,#8F
        out (#99),a
        ld b,64                 ; timeout, about 7 lines
SP_P:   in a,(#99)
        rrca
        jr c,SP_H
        djnz SP_P
SP_H:   ld a,d
        out (#99),a
        ld a,#80+18
        out (#99),a
        xor a
        out (#99),a
        ld a,#8F
        out (#99),a
        ret

; IM2ISR: every interrupt once IM2 is on. FH -> line split, F -> VBlank,
; anything else -> the BIOS handler at #0038 (H.KEYI then ignores it).
IM2ISR: push af
        push bc
        push de
        push hl
        ld a,1
        out (#99),a
        ld a,#8F
        out (#99),a
        in a,(#99)              ; S#1, clears FH
        ld b,a
        xor a
        out (#99),a
        ld a,#8F
        out (#99),a             ; R#15 = 0
        rrc b
        jr c,IM_L
        in a,(#99)              ; S#0, clears F
        rlca
        jr nc,IM_X
        call ISR_VB
IM_R:   pop hl
        pop de
        pop bc
        pop af
        ei
        reti
IM_L:   call LINEIRQ
        jr IM_R
IM_X:   pop hl
        pop de
        pop bc
        pop af
        jp #0038

IM2ON:  db 0

; CDARK: the darker twin of each colour of the default MSX2 palette, for the
; bottom 4 lines of every game sprite. 0 stays transparent; a colour with no
; darker twin in the palette (black, dark blue, dark red, dark yellow, dark
; green) maps to itself and simply gets no shadow.
;          0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15
CDARK:  db 0, 1,12, 2, 4, 4, 6, 5, 6, 8,10,10,12, 6, 1,14

ENGINE_END:
VECT    equ #CE00               ; 257 bytes, built by ACTIVATE
VJP     equ #CFCF
