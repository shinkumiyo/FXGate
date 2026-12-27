param([switch]$Stop,[switch]$NoBrowser)
$ErrorActionPreference='Stop'
$exe=Join-Path $PSScriptRoot 'fxgate.exe'
$url='http://127.0.0.1:7816/'
function Test-FXGateReady {
    try {return (Invoke-RestMethod -Uri ($url+'health') -TimeoutSec 1).Trim() -eq 'FXGate OK'} catch {return $false}
}
$owned=Get-Process -Name 'fxgate' -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $exe}
if($Stop) {
    foreach($process in $owned){Stop-Process -InputObject $process}
    exit 0
}
if(-not $owned) {
    if(Test-FXGateReady){throw 'A different FXGate instance is using port 7816.'}
    $started=Start-Process -FilePath $exe -WorkingDirectory $PSScriptRoot -WindowStyle Hidden -PassThru -RedirectStandardError (Join-Path $PSScriptRoot 'fxgate.log')
}
for($i=0;$i -lt 40;$i++){
    if($started -and $started.HasExited){throw 'FXGate failed to start. Check fxgate.log.'}
    if(Test-FXGateReady){
        if(-not $NoBrowser){Start-Process $url}
        exit 0
    }
    Start-Sleep -Milliseconds 150
}
throw 'FXGate startup timed out. Check fxgate.log.'
