# Smoke test for the project member APIs:
#   POST   /api/projects/{projectId}/members          (add a member)
#   DELETE /api/projects/{projectId}/members/{userId} (remove a member)
# Usage: start the app, then run
#   powershell -ExecutionPolicy Bypass -File scripts\smoke-project-members.ps1
# It creates fresh users/team/projects each run (names include a timestamp),
# so it can be run repeatedly without resetting the DB.
# NOTE: keep this file ASCII only (Windows PowerShell 5.1 misreads BOM-less UTF-8).

param([string]$Base = "http://localhost:8080")

$ErrorActionPreference = "Stop"
$suffix = Get-Date -Format "yyyyMMddHHmmss"
$password = "password123"
$results = @()

function Call([string]$Method, [string]$Path, [string]$Token, $Body, [string]$RawBody) {
    $params = @{ Uri = "$Base$Path"; Method = $Method; UseBasicParsing = $true }
    if ($Token) { $params.Headers = @{ Authorization = "Bearer $Token" } }
    if ($RawBody) {
        $params.ContentType = "application/json"
        $params.Body = $RawBody
    } elseif ($null -ne $Body) {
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

function Get-UserId([string]$Token) {
    $me = Call GET "/api/users/me" $Token
    Expect "users/me" $me 200
    return $me.Json.id
}

function Check([string]$Case, $Expected, $Actual) {
    $ok = ("$Expected" -eq "$Actual")
    $script:results += [pscustomobject]@{
        Case = $Case; Expected = $Expected; Actual = $Actual; Result = $(if ($ok) { "OK" } else { "NG" })
    }
}

# ---- setup ----
# alice: OWNER of team T, creator of project P
# bob:   MEMBER of team T (not yet in P)
# dave:  MEMBER of team T (not yet in P)
# carol: in a different team (not in T)
$alice = New-UserToken "alice"
$bob = New-UserToken "bob"
$dave = New-UserToken "dave"
$carol = New-UserToken "carol"
$aliceId = Get-UserId $alice
$bobId = Get-UserId $bob
$daveId = Get-UserId $dave
$carolId = Get-UserId $carol

$team = Call POST "/api/teams" $alice @{ name = "smoke$suffix" }
Expect "create team" $team 201
$teamId = $team.Json.team.id
Expect "bob joins" (Call POST "/api/teams/join" $bob @{ code = $team.Json.code }) 201
Expect "dave joins" (Call POST "/api/teams/join" $dave @{ code = $team.Json.code }) 201
Expect "carol creates her own team" (Call POST "/api/teams" $carol @{ name = "other$suffix" }) 201

$project = Call POST "/api/teams/$teamId/projects" $alice @{ name = "P$suffix" }
Expect "create project" $project 201
$projectId = $project.Json.id

# ---- cases ----
Check "0  bob GET project before being added" 404 (Call GET "/api/projects/$projectId" $bob).Status

$r = Call POST "/api/projects/$projectId/members" $alice @{ userId = $bobId }
Check "1  alice adds bob: status" 201 $r.Status
Check "1  alice adds bob: userId" $bobId $r.Json.userId
Check "1  alice adds bob: name" "bob" $r.Json.name
Check "1  alice adds bob: joinedAt not null" "True" ($null -ne $r.Json.joinedAt)
Write-Host "case 1 body: $($r.Text)"

Check "2  bob GET project after being added" 200 (Call GET "/api/projects/$projectId" $bob).Status

$r = Call GET "/api/projects/$projectId/members" $alice
Check "3  members: totalElements" 2 $r.Json.page.totalElements
Check "3  members: first is alice (creator joined first)" $aliceId $r.Json.content[0].userId
Check "3  members: second is bob" $bobId $r.Json.content[1].userId

Check "4  alice adds bob again: 409" 409 (Call POST "/api/projects/$projectId/members" $alice @{ userId = $bobId }).Status
Check "5  alice adds herself: 409" 409 (Call POST "/api/projects/$projectId/members" $alice @{ userId = $aliceId }).Status

$r = Call POST "/api/projects/$projectId/members" $bob @{ userId = $daveId }
Check "6  bob (member, not creator) adds dave: 403" 403 $r.Status
Check "6b dave was not added" 404 (Call GET "/api/projects/$projectId" $dave).Status

$other = Call POST "/api/projects/$projectId/members" $alice @{ userId = $carolId }
Check "7  alice adds carol (other team): 404" 404 $other.Status
$none = Call POST "/api/projects/$projectId/members" $alice @{ userId = 999999999 }
Check "8  alice adds nonexistent user: 404" 404 $none.Status
Check "8b same message for other-team user and nonexistent user" "True" ($other.Json.message -eq $none.Json.message)
Write-Host "case 7/8 message: $($other.Json.message)"

Check "9  body {} (userId missing): 400" 400 (Call POST "/api/projects/$projectId/members" $alice @{}).Status
Check "10 userId is a string: 400" 400 (Call POST "/api/projects/$projectId/members" $alice $null '{"userId":"abc"}').Status
Check "11 carol (not a member of P) adds: 404" 404 (Call POST "/api/projects/$projectId/members" $carol @{ userId = $daveId }).Status
Check "12 nonexistent project: 404" 404 (Call POST "/api/projects/999999999/members" $alice @{ userId = $daveId }).Status
Check "13 no token: 401" 401 (Call POST "/api/projects/$projectId/members" $null @{ userId = $daveId }).Status

$r = Call POST "/api/projects/$projectId/members" $alice @{ userId = $daveId }
Check "14 alice adds dave: 201" 201 $r.Status
Check "14b members: totalElements" 3 (Call GET "/api/projects/$projectId/members" $alice).Json.page.totalElements

# ---- DELETE /api/projects/{projectId}/members/{userId} (members now: alice, bob, dave) ----
Check "17 bob (member, not creator) removes dave: 403" 403 (Call DELETE "/api/projects/$projectId/members/$daveId" $bob).Status
Check "17b dave is still a member" 200 (Call GET "/api/projects/$projectId" $dave).Status
Check "17c bob (not creator) removes creator alice: 403 (not 422)" 403 (Call DELETE "/api/projects/$projectId/members/$aliceId" $bob).Status
Check "18 alice removes herself (creator): 422" 422 (Call DELETE "/api/projects/$projectId/members/$aliceId" $alice).Status
Check "18b alice is still a member" 200 (Call GET "/api/projects/$projectId" $alice).Status

$notMember = Call DELETE "/api/projects/$projectId/members/$carolId" $alice
Check "19 alice removes carol (not a member): 404" 404 $notMember.Status
$noUser = Call DELETE "/api/projects/$projectId/members/999999999" $alice
Check "19b alice removes nonexistent user: 404" 404 $noUser.Status
Check "19c same message for both" "True" ($notMember.Json.message -eq $noUser.Json.message)
Write-Host "case 19 message: $($notMember.Json.message)"

Check "20 carol (not a member of P) removes dave: 404" 404 (Call DELETE "/api/projects/$projectId/members/$daveId" $carol).Status
Check "21 nonexistent project: 404" 404 (Call DELETE "/api/projects/999999999/members/$daveId" $alice).Status
Check "22 no token: 401" 401 (Call DELETE "/api/projects/$projectId/members/$daveId" $null).Status

$r = Call DELETE "/api/projects/$projectId/members/$daveId" $alice
Check "23 alice removes dave: 204" 204 $r.Status
Check "23b dave can no longer see the project" 404 (Call GET "/api/projects/$projectId" $dave).Status
Check "23c members: totalElements" 2 (Call GET "/api/projects/$projectId/members" $alice).Json.page.totalElements
Check "23d bob is still a member" 200 (Call GET "/api/projects/$projectId" $bob).Status
Check "24 alice removes dave again: 404" 404 (Call DELETE "/api/projects/$projectId/members/$daveId" $alice).Status
Check "25 alice re-adds dave: 201" 201 (Call POST "/api/projects/$projectId/members" $alice @{ userId = $daveId }).Status

# deleteProject: the 403 case that could not be checked before
Check "15 bob (member, not creator) deletes project: 403" 403 (Call DELETE "/api/projects/$projectId" $bob).Status
Check "15b project still exists" 200 (Call GET "/api/projects/$projectId" $alice).Status
Check "16 alice deletes project with 3 members: 204" 204 (Call DELETE "/api/projects/$projectId" $alice).Status
Check "16b project is gone" 404 (Call GET "/api/projects/$projectId" $alice).Status

# ---- report ----
$results | Format-Table Case, Expected, Actual, Result -AutoSize
$ng = @($results | Where-Object { $_.Result -eq "NG" }).Count
Write-Host "NG: $ng / $($results.Count)"
if ($ng -gt 0) { exit 1 }
