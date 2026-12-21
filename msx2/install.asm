; Bank 2 of the MSX2 ROM, mapped at #8000 by the boot stub at #4004.
; Copies the engine to RAM (#C000) and initialises it.
        org #8000
        ; turbo R boots cartridges on the R800; the game is CPU-paced and the
        ; engine's raster timing assumes a Z80, so switch back (CHGCPU, Z80 mode)
        ld a,(#002D)            ; MSX version: 3 = turbo R
        cp 3
        jr c,NOTR
        ld a,#80                ; Z80 mode, update the turbo LED
        call #0180
NOTR:   ld hl,ENG
        ld de,#C000
        ld bc,ENGLEN
        ldir
        jp #C01B                ; J_INIT, returns to the boot stub
ENG:    incbin "engine.bin"
ENGLEN  equ $-ENG
