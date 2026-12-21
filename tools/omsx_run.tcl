# Generic openMSX driver. env: OUT (dir), SHOTS "t ..." seconds, KEYS "t:row:mask[:dur] ...",
# TRACE "addr ..." (log PC hits), QUIT seconds
proc opt {n d} { global env; if {[info exists env($n)]} { return $env($n) }; return $d }
set ::OUT [opt OUT work]
file mkdir $::OUT
set throttle [opt THROTTLE off]
set ::LOG [open [file join $::OUT log.txt] w]
proc dump {tag} {
    set f [open [file join $::OUT "vram-$tag.bin"] wb]; fconfigure $f -translation binary
    puts -nonewline $f [debug read_block VRAM 0 [expr {[debug size VRAM]}]]; close $f
    set f [open [file join $::OUT "ram-$tag.bin"] wb]; fconfigure $f -translation binary
    puts -nonewline $f [debug read_block memory 0 65536]; close $f
    set r ""
    for {set i 0} {$i < 28} {incr i} { append r [format "%02X " [debug read "VDP regs" $i]] }
    puts $::LOG "t=$tag regs $r"; flush $::LOG
    screenshot [file join $::OUT "shot-$tag.png"]
}
foreach t [opt SHOTS {}] { after time $t "dump $t" }
foreach k [opt KEYS {}] {
    lassign [split $k :] t r m d
    if {$d eq ""} { set d 0.2 }
    after time $t "keymatrixdown $r $m; after time $d {keymatrixup $r $m}"
}
foreach a [opt TRACE {}] {
    debug breakpoint create -address $a -command "puts \$::LOG \"hit $a t=\[machine_info time\]\"; flush \$::LOG"
}
after time [opt QUIT 30] { close $::LOG; exit }
foreach r [opt WPRANGE {}] {
    lassign [split $r :] lo hi
    debug set_watchpoint write_mem [list $lo $hi] {} "puts \$::LOG \[format {wp pc=%04X addr=%04X t=%.2f} \[reg PC\] \$::wp_last_address \[machine_info time\]\]; flush \$::LOG"
}
proc satsample {} {
    set s [debug read_block VRAM 0x1C00 128]
    binary scan $s c* b
    set v ""
    foreach {y x p c} $b { append v [format "%d,%d " [expr {$y & 255}] [expr {$x & 255}]] }
    puts $::LOG "sat [machine_info time] $v"
    after time 0.05 satsample
}
if {[opt SATLOG 0]} { after time 3 satsample }
# VRAMLOG: log BIOS VRAM calls: name pc-of-caller addr len
proc vlog {name} {
    set sp [reg SP]
    set ret [expr {[peek $sp] | ([peek [expr {$sp+1}]] << 8)}]
    switch $name {
        WRTVRM { set a [reg HL]; set n 1 }
        RDVRM  { set a [reg HL]; set n 1 }
        LDIRVM { set a [reg DE]; set n [reg BC] }
        LDIRMV { set a [reg HL]; set n [reg BC] }
        FILVRM { set a [reg HL]; set n [reg BC] }
        WRTVDP { set a [reg C]; set n [reg B] }
    }
    puts $::LOG [format "v %s %04X %04X %d %.3f" $name [expr {$ret-3}] $a $n [machine_info time]]
}
if {[opt VRAMLOG 0]} {
    foreach {n a} {WRTVRM 0x4D RDVRM 0x4A LDIRVM 0x5C LDIRMV 0x59 FILVRM 0x56 WRTVDP 0x47} {
        debug breakpoint create -address $a -command "vlog $n"
    }
}
# FILL "t:addr:len:val ..." poke a range at time t
foreach k [opt FILL {}] {
    lassign [split $k :] t a n v
    after time $t "for {set i 0} {\$i < $n} {incr i} { poke \[expr {$a + \$i}\] $v }"
}
