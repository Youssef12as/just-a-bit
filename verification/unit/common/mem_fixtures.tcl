# mem_fixtures.tcl: writes the .mem fixtures used by the image tests.
#
# Fixtures are generated into each test's run directory under build/ and are
# never committed. The expected words below are written out here on purpose,
# separately from mem_image_pkg.vhd, so the reader is checked against an
# independent source. Encodings follow docs/architecture/01 section 1:
#   addr 0 = 00000004  reset entry
#   addr 4 = 29000000  IN  R1
#   addr 5 = 42240000  ADD R2, R1, R1
#   addr 6 = 30400000  OUT R2
#   addr 7 = 08000000  HLT

namespace eval mem_fixtures {
    variable depth 4096
    variable compat {0 00000004  4 29000000  5 42240000  6 30400000  7 08000000}
}

# Returns the image as a list of 4096 line strings, with optional
# {address text ...} overrides applied.
proc mem_fixtures::lines {{overrides {}}} {
    variable depth
    variable compat
    set img [lrepeat $depth 00000000]
    foreach {addr text} [concat $compat $overrides] {
        lset img $addr $text
    }
    return $img
}

# Writes lines joined by eol (\n or \r\n) byte for byte.
proc mem_fixtures::write {path lines eol {final_eol 1}} {
    set data [join $lines $eol]
    if {$final_eol} {
        append data $eol
    }
    set f [open $path w]
    fconfigure $f -translation binary
    puts -nonewline $f $data
    close $f
}

proc mem_fixtures::generate {dir} {
    set good [lines]
    write [file join $dir good_lf.mem]           $good "\n"
    write [file join $dir good_crlf.mem]         $good "\r\n"
    write [file join $dir good_no_final_eol.mem] $good "\n" 0
    write [file join $dir wrong_word.mem]        [lines {6 30500000}] "\n"
    write [file join $dir truncated.mem]         [lrange $good 0 end-1] "\n"
    write [file join $dir extra_line.mem]        [concat $good [list 00000000]] "\n"
    write [file join $dir lowercase.mem]         [lines {100 0000abcd}] "\n"
    write [file join $dir short_word.mem]        [lines {4 2900000}] "\n"
    write [file join $dir long_word.mem]         [lines {4 290000000}] "\n"
    write [file join $dir prefixed.mem]          [lines {4 0x290000}] "\n"
    write [file join $dir trailing_space.mem]    [lines {4 {29000000 }}] "\n"
    write [file join $dir blank_line.mem]        [lines {10 {}}] "\n"
}
