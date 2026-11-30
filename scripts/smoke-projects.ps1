# Smoke test for GET /api/projects (project list).
# Usage: start the app, then run
#   powershell -ExecutionPolicy Bypass -File scripts\smoke-projects.ps1
# It creates fresh users/team/projects each run (names include a timestamp),
# so it can be run repeatedly without resetting the DB.
# NOTE: keep this file ASCII only (Windows PowerShell 5.1 misreads BOM-less UTF-8).

param([string]$Base = "http://localhost:8080")

$ErrorActionPreference = "Stop"
$suffix = Get-Date -Format "yyyyMMddHHmmss"
$password = "password123"
$results = @()

function Call([string]$Method, [string]$Path, [string]$Token, $Body) {
    $params = @{ Uri = "$Base$Path"; Method = $Method; UseBasicParsing = $true }
    if ($Token) { $params.Headers = @{ Authorization = "Bearer $Token" } }
    if ($null -ne $Body) {
        $params.ContentType = "application/json"
        $params.Body = ($Body | ConvertTo-Json -Compress)
    }
    try {
        $res = Invoke-WebRequest @params
        $status = [int]$res.StatusCode
        $text = $res.Content
    } catch [System.Net.WebException] {
        if ($null -eq $_.Exception.Response) { throw "Cannot connect to $Base. Is the app running?" }
        $status = [int]$_.Exception.Response.StatusCode
        $reader = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream())
        $text = $reader.ReadToEnd()
    }
    $json = $null
    if ($text) { try { $json = $text | ConvertFrom-Json } catch { } }
    return [pscustomobject]@{ Status = $status; Json = $json; Text = $text }
}

function Expect([string]$What, $Response, [int]$Status) {
    if ($Response.Status -ne $Status) {
        throw "$What failed: expected $Status but got $($Response.Status): $($Response.Text)"
    }
}

function New-UserToken([string]$Name) {
    $email = "$Name.$suffix@example.com"
    Expect "signup $Name" (Call POST "/api/auth/signup" $null @{ name = $Name; email = $email; password = $password }) 201
    $login = Call POST "/api/auth/login" $null @{ email = $email; password = $password }
    Expect "login $Name" $login 200
    return $login.Json.accessToken
}

function Check([string]$Case, $Expected, $Actual) {
    $ok = ("$Expected" -eq "$Actual")
    $script:results += [pscustomobject]@{
        Case = $Case; Expected = $Expected; Actual = $Actual; Result = $(if ($ok) { "OK" } else { "NG" })
    }
}

# project names in the response, sorted by ordinal comparison (independent of DB collation)
function Names($Response) {
    $names = [string[]]@($Response.Json.content | ForEach-Object { $_.name })
    [System.Array]::Sort($names, [System.StringComparer]::Ordinal)
    return $names -join ","
}

# ---- setup: alice (OWNER) and bob (MEMBER) in one team, carol in no team ----
$alice = New-UserToken "alice"
$bob = New-UserToken "bob"
$carol = New-UserToken "carol"

$team = Call POST "/api/teams" $alice @{ name = "smoke$suffix" }
Expect "create team" $team 201
$teamId = $team.Json.team.id
Expect "join team" (Call POST "/api/teams/join" $bob @{ code = $team.Json.code }) 201

# created in this order, so createdAt ascending is: Alpha, beta_1, 100%, alpine
foreach ($n in "Alpha", "beta_1", "100%", "alpine") {
    Expect "create project $n" (Call POST "/api/teams/$teamId/projects" $alice @{ name = $n }) 201
}
Expect "create project BobOnly" (Call POST "/api/teams/$teamId/projects" $bob @{ name = "BobOnly" }) 201

# ---- cases ----
$r = Call GET "/api/projects" $alice
Check "1  alice: status" 200 $r.Status
Check "1  alice: names" "100%,Alpha,alpine,beta_1" (Names $r)
Check "1  alice: totalElements" 4 $r.Json.page.totalElements
$defaultOrder = ($r.Json.content | ForEach-Object { $_.name }) -join ","

$r = Call GET "/api/projects" $bob
Check "2  bob: names (only own project)" "BobOnly" (Names $r)
Check "2  bob: totalElements" 1 $r.Json.page.totalElements

Check "3  keyword=alp" "Alpha,alpine" (Names (Call GET "/api/projects?keyword=alp" $alice))
Check "3b keyword=ALP (case-insensitive)" "Alpha,alpine" (Names (Call GET "/api/projects?keyword=ALP" $alice))
Check "4  keyword=_ (not a wildcard)" "beta_1" (Names (Call GET "/api/projects?keyword=_" $alice))
Check "5  keyword=% (not a wildcard)" "100%" (Names (Call GET "/api/projects?keyword=%25" $alice))

$r = Call GET "/api/projects?sort=createdAt,desc" $alice
Check "6  sort=createdAt,desc: first" "alpine" $r.Json.content[0].name
$r = Call GET "/api/projects?sort=createdAt,asc" $alice
Check "6b sort=createdAt,asc: first" "Alpha" $r.Json.content[0].name

Check "7  sort=foo: status" 400 (Call GET "/api/projects?sort=foo" $alice).Status

$r = Call GET "/api/projects?size=2&page=1" $alice
Check "8  size=2&page=1: content count" 2 @($r.Json.content).Count
Check "8  size=2&page=1: totalElements" 4 $r.Json.page.totalElements
Check "8  size=2&page=1: totalPages" 2 $r.Json.page.totalPages

$r = Call GET "/api/projects?keyword=zzz" $alice
Check "9  keyword=zzz: status" 200 $r.Status
Check "9  keyword=zzz: totalElements" 0 $r.Json.page.totalElements

Check "10 no token: status" 401 (Call GET "/api/projects" $null).Status

$r = Call GET "/api/projects" $carol
Check "11 carol (no projects): status" 200 $r.Status
Check "11 carol (no projects): totalElements" 0 $r.Json.page.totalElements

Check "12 size=5000: page.size capped" 100 (Call GET "/api/projects?size=5000" $alice).Json.page.size

# ---- report ----
$results | Format-Table Case, Expected, Actual, Result -AutoSize
Write-Host "default order (alice, no sort): $defaultOrder"
$ng = @($results | Where-Object { $_.Result -eq "NG" }).Count
Write-Host "NG: $ng / $($results.Count)"
if ($ng -gt 0) { exit 1 }
