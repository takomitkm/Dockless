# Docker-compatible API checks against the Podman guest (Windows host)
param([string]$Base = 'http://127.0.0.1:2375/v1.40')
$fail = 0
function Check($c,$m){ if($c){Write-Host "[PASS] $m"}else{Write-Host "[FAIL] $m";$script:fail++} }
function Curl($method,$path,$body=$null) {
    $args = @('-sS','--max-time','15','-X',$method,"$Base$path")
    if ($body) { $args += @('-H','Content-Type: application/json','-d',$body) }
    $out = & curl.exe @args 2>&1
    return @{ Code = $LASTEXITCODE; Body = ($out -join "`n") }
}
Write-Host "== Docker API compatibility =="
$r = Curl GET '/version'; Check ($r.Code -eq 0 -and $r.Body -match 'Version') "GET /version"
$r = Curl GET '/info'; Check ($r.Code -eq 0 -and $r.Body -match 'MemTotal|Containers') "GET /info"
$r = Curl GET '/containers/json?all=true'; Check ($r.Code -eq 0) "GET /containers/json"
$r = Curl GET '/images/json'; Check ($r.Code -eq 0 -and $r.Body -match 'nginx-local') "GET /images/json"
$cname = 'api-compat-' + (Get-Date -Format 'HHmmss')
$body = '{"Image":"localhost/nginx-local:latest","ExposedPorts":{"80/tcp":{}},"HostConfig":{"PortBindings":{"80/tcp":[{"HostPort":"18083"}]},"RestartPolicy":{"Name":"no"}}}'
$r = Curl POST "/containers/create?name=$cname" $body
Write-Host $r.Body
Check ($r.Code -eq 0 -and $r.Body -match '"Id"') "POST /containers/create"
$id = ($r.Body | ConvertFrom-Json).Id
$r = Curl POST "/containers/$id/start"; Check ($r.Code -eq 0) "POST /containers/{id}/start"
Start-Sleep 2
$r = Curl GET '/containers/json?all=true'; Check ($r.Body -match $cname) "container appears in list"
$r = Curl GET "/containers/$id/logs?stdout=1&stderr=1&tail=20"; Check ($r.Code -eq 0) "GET /containers/{id}/logs"
$r = Curl POST "/containers/$id/restart"; Check ($r.Code -eq 0) "POST /containers/{id}/restart"
$r = Curl POST "/containers/$id/stop"; Check ($r.Code -eq 0) "POST /containers/{id}/stop"
$r = Curl DELETE "/containers/$id?v=true&force=true"; Check ($r.Code -eq 0) "DELETE /containers/{id}"
$vname = 'api-compat-vol-' + (Get-Date -Format 'HHmmss')
$r = Curl POST '/volumes/create' ('{"Name":"' + $vname + '"}'); Check ($r.Code -eq 0 -and $r.Body -match $vname) "POST /volumes/create"
$r = Curl GET '/volumes'; Check ($r.Body -match $vname) "GET /volumes"
$r = Curl DELETE "/volumes/$vname?force=true"; Check ($r.Code -eq 0) "DELETE /volumes/{name}"
$nname = 'api-compat-net-' + (Get-Date -Format 'HHmmss')
$r = Curl POST '/networks/create' ('{"Name":"' + $nname + '","Driver":"bridge"}'); Check ($r.Code -eq 0 -and $r.Body -match '"Id"') "POST /networks/create"
$r = Curl GET '/networks'; Check ($r.Body -match $nname) "GET /networks"
$r = Curl DELETE "/networks/$nname"; Check ($r.Code -eq 0) "DELETE /networks/{id}"
Write-Host "API failures: $fail"
exit $(if($fail -gt 0){1}else{0})
