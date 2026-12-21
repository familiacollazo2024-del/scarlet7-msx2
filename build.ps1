# Regenerates src/scarlet7.asm from the ROM and checks it reassembles byte for byte.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
python tools/disasm.py "Scarlet 7.rom" src/scarlet7.asm tools/hints.txt
$env:PATH = "C:\msys64\mingw64\bin;" + $env:PATH   # pasmo.exe needs the mingw64 libstdc++
& .\pasmo-0.5.5\pasmo.exe --bin src\scarlet7.asm build.bin
if ((Get-FileHash build.bin).Hash -eq (Get-FileHash "Scarlet 7.rom").Hash) { "OK: build.bin == Scarlet 7.rom" } else { throw "MISMATCH" }
