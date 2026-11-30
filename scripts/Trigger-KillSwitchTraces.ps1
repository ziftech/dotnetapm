# VM side of Prove-KillSwitchAndParenting.sh.
# Posts checkouts with distinct tracking IDs while Contoso:Trace:Enabled is true, then false, then true.
# Prints TID_ON / TID_OFF / TID_RESTORED for the laptop script to look up in Elasticsearch.
$ErrorActionPreference = 'Stop'
$cfg = 'C:\lab\app\ShipmentsWeb\Web.config'
if (-not (Test-Path $cfg)) { throw "missing $cfg" }
Import-Module WebAdministration

function Set-AppSetting([string]$k, [string]$v) {
  [xml]$x = Get-Content $cfg
  $a = $x.SelectSingleNode('/configuration/appSettings')
  $n = $a.SelectSingleNode("add[@key='$k']")
  if (-not $n) {
    $n = $x.CreateElement('add'); $n.SetAttribute('key', $k); [void]$a.AppendChild($n)
  }
  $n.SetAttribute('value', $v)
  $x.Save($cfg)
  Restart-WebAppPool SharedPool
  Start-Sleep -Seconds 5
}

function Post-Checkout([string]$tid) {
  # Warm-up request after recycle, then the measured one.
  cmd /c "curl -sS -o NUL http://127.0.0.1/web/" | Out-Null
  $code = cmd /c "curl -sS -o NUL -w %{http_code} -X POST --data-urlencode trackingId=$tid --data-urlencode lane=DXB-AMM --data-urlencode weightKg=5 http://127.0.0.1/web/Checkout"
  return $code
}

$suffix = [guid]::NewGuid().ToString('N').Substring(0, 6)
$on = "KSON-$suffix"; $off = "KSOFF-$suffix"; $back = "KSBACK-$suffix"

Set-AppSetting 'Contoso:Trace:Enabled' 'true'
$c1 = Post-Checkout $on
Set-AppSetting 'Contoso:Trace:Enabled' 'false'
$c2 = Post-Checkout $off
Set-AppSetting 'Contoso:Trace:Enabled' 'true'
$c3 = Post-Checkout $back

Write-Output "TID_ON=$on code=$c1"
Write-Output "TID_OFF=$off code=$c2"
Write-Output "TID_RESTORED=$back code=$c3"
if ($c1 -ne '200' -or $c2 -ne '200' -or $c3 -ne '200') { throw "checkout failed on=$c1 off=$c2 restored=$c3" }
