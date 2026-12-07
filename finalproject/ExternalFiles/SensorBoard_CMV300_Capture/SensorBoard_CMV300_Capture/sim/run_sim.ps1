param(
    [ValidateSet('packer', 'integration')]
    [string]$Suite = 'packer',
    [string]$VivadoRoot = 'C:/Xilinx/Vivado/2022.2'
)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$runDir = Join-Path $projectRoot "tmp/sim/$Suite"
New-Item -ItemType Directory -Force -Path $runDir | Out-Null
$xvlog = Join-Path $VivadoRoot 'bin/xvlog.bat'
$xelab = Join-Path $VivadoRoot 'bin/xelab.bat'
if (!(Test-Path -LiteralPath $xvlog) -or !(Test-Path -LiteralPath $xelab)) {
    throw 'Vivado simulator not found; pass -VivadoRoot with the installation directory.'
}

Push-Location $runDir
try {
    if ($Suite -eq 'packer') {
        $top = 'tb_cmv300_packer'
        & $xvlog -sv "$projectRoot/hdl/CMV300_Capture.v" "$PSScriptRoot/tb_cmv300_packer.v"
        if ($LASTEXITCODE -ne 0) { throw 'Packer compilation failed.' }
        $tops = @('-top', $top)
    } else {
        $top = 'tb_lab10'
        & $xvlog -sv -work work `
            "$VivadoRoot/data/ip/xpm/xpm_cdc/hdl/xpm_cdc.sv" `
            "$VivadoRoot/data/ip/xpm/xpm_memory/hdl/xpm_memory.sv" `
            "$VivadoRoot/data/ip/xpm/xpm_fifo/hdl/xpm_fifo.sv"
        if ($LASTEXITCODE -ne 0) { throw 'XPM compilation failed.' }
        $hdl = Get-ChildItem -LiteralPath "$projectRoot/hdl" -Filter '*.v' |
            Select-Object -ExpandProperty FullName
        & $xvlog -sv -work work "$VivadoRoot/data/verilog/src/glbl.v" @hdl `
            "$PSScriptRoot/cmv300_model.v" "$PSScriptRoot/axi_ram_model.v" "$PSScriptRoot/tb_lab10.v"
        if ($LASTEXITCODE -ne 0) { throw 'Integration compilation failed.' }
        $tops = @('-top', $top, '-top', 'glbl')
    }
    # The local Vivado installation has no xsim.bat; xelab can run its snapshot.
    & $xelab -a -R -O3 -debug typical @tops -snapshot $top 2>&1 |
        Tee-Object -FilePath 'sim.log'
    if ($LASTEXITCODE -ne 0) { throw 'Elaboration or simulation failed.' }
    $log = Get-Content -LiteralPath 'sim.log' -Raw
    if ($log -notmatch 'RESULT: ALL PASS' -or $log -match 'RESULT: FAIL|TB: FAIL|FATAL_ERROR|Fatal:|ERROR:') {
        throw "Testbench did not pass; inspect $runDir/sim.log"
    }
} finally {
    Pop-Location
}
