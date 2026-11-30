# Smoke test for the team leave / member remove APIs:
#   DELETE /api/teams/{teamId}/members/me        (leave)
#   DELETE /api/teams/{teamId}/members/{userId}  (remove a member, OWNER only)
# Usage: start the app, then run
#   powershell -ExecutionPolicy Bypass -File scripts\smoke-team-members.ps1
# It creates fresh users/teams/projects each run (names include a timestamp),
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

function MemberCount([string]$Path, [string]$Token) {
    return @((Call GET $Path $Token).Json.content).Count
}

# ---- setup ----
# Team A:  alice = OWNER (sole), bob / carol / erin = MEMBER
#   project P1 (creator alice, members alice + carol + erin): t1 (assigned to carol), t2 (assigned to erin)
#   project P2 (creator bob, member bob only)
# Team B:  alice = OWNER, bob promoted to OWNER, no projects
# Team D:  dave = OWNER (a different team; must not be touched)
#   project PD (creator dave): task td
$alice = New-UserToken "alice"
$bob = New-UserToken "bob"
$carol = New-UserToken "carol"
$dave = New-UserToken "dave"
$erin = New-UserToken "erin"
$aliceId = Get-UserId $alice
$bobId = Get-UserId $bob
$carolId = Get-UserId $carol
$erinId = Get-UserId $erin

$team = Call POST "/api/teams" $alice @{ name = "mem$suffix" }
Expect "create team A" $team 201
$teamId = $team.Json.team.id
$teamCode = $team.Json.code
Expect "bob joins A" (Call POST "/api/teams/join" $bob @{ code = $teamCode }) 201
Expect "carol joins A" (Call POST "/api/teams/join" $carol @{ code = $teamCode }) 201
Expect "erin joins A" (Call POST "/api/teams/join" $erin @{ code = $teamCode }) 201

$p1 = Call POST "/api/teams/$teamId/projects" $alice @{ name = "P1$suffix" }
Expect "create P1" $p1 201
$p1Id = $p1.Json.id
Expect "alice adds carol to P1" (Call POST "/api/projects/$p1Id/members" $alice @{ userId = $carolId }) 201
Expect "alice adds erin to P1" (Call POST "/api/projects/$p1Id/members" $alice @{ userId = $erinId }) 201
$p2 = Call POST "/api/teams/$teamId/projects" $bob @{ name = "P2$suffix" }
Expect "create P2 (by bob)" $p2 201
$p2Id = $p2.Json.id

$t1 = Call POST "/api/projects/$p1Id/tasks" $alice @{ title = "t1"; assignedTo = $carolId }
Expect "create t1" $t1 201
$t2 = Call POST "/api/projects/$p1Id/tasks" $alice @{ title = "t2"; assignedTo = $erinId }
Expect "create t2" $t2 201
$t1Path = "/api/tasks/$($t1.Json.id)"
$t2Path = "/api/tasks/$($t2.Json.id)"

$teamB = Call POST "/api/teams" $alice @{ name = "memB$suffix" }
Expect "create team B" $teamB 201
$teamBId = $teamB.Json.team.id
Expect "bob joins B" (Call POST "/api/teams/join" $bob @{ code = $teamB.Json.code }) 201
Expect "alice promotes bob in B" (Call PATCH "/api/teams/$teamBId/members/$bobId/role" $alice @{ role = "OWNER" }) 200

$teamD = Call POST "/api/teams" $dave @{ name = "other$suffix" }
Expect "create team D" $teamD 201
$teamDId = $teamD.Json.team.id
$pd = Call POST "/api/teams/$teamDId/projects" $dave @{ name = "PD$suffix" }
Expect "create PD" $pd 201
$pdId = $pd.Json.id
$td = Call POST "/api/projects/$pdId/tasks" $dave @{ title = "td" }
Expect "create td" $td 201
$tdPath = "/api/tasks/$($td.Json.id)"

# ---- cases ----
# 0: state before
Check "0  before: team A members: 4" 4 (MemberCount "/api/teams/$teamId/members" $alice)
Check "0  before: P1 members: 3" 3 (MemberCount "/api/projects/$p1Id/members" $alice)
Check "0  before: t1 assigned to carol" $carolId (Call GET $t1Path $alice).Json.assignedTo
Check "0  before: t2 assigned to erin" $erinId (Call GET $t2Path $alice).Json.assignedTo

# 1: leave failures
Check "1  dave (not a member of A) leaves A: 404" 404 (Call DELETE "/api/teams/$teamId/members/me" $dave).Status
Check "1b nonexistent team: 404" 404 (Call DELETE "/api/teams/999999999/members/me" $alice).Status
Check "1c no token: 401" 401 (Call DELETE "/api/teams/$teamId/members/me" $null).Status
Check "2  alice (sole OWNER) leaves A: 422" 422 (Call DELETE "/api/teams/$teamId/members/me" $alice).Status
Check "3  bob (creator of P2) leaves A: 422" 422 (Call DELETE "/api/teams/$teamId/members/me" $bob).Status
Check "3b bob is still a member of A" 200 (Call GET "/api/teams/$teamId" $bob).Status
Check "3b P2 still exists" 200 (Call GET "/api/projects/$p2Id" $bob).Status
Check "3b after the failures, team A members: 4" 4 (MemberCount "/api/teams/$teamId/members" $alice)
Check "3b after the failures, t1 still assigned to carol" $carolId (Call GET $t1Path $alice).Json.assignedTo

# 4: a MEMBER leaves (assigned task is kept, assignee cleared)
$r = Call DELETE "/api/teams/$teamId/members/me" $carol
Check "4  carol (MEMBER) leaves A: 204" 204 $r.Status
Check "4  204 has no body" "" $r.Text
Check "4b team A: 404 for carol" 404 (Call GET "/api/teams/$teamId" $carol).Status
Check "4b P1: 404 for carol" 404 (Call GET "/api/projects/$p1Id" $carol).Status
Check "4c t1 still exists" 200 (Call GET $t1Path $alice).Status
Check "4c t1 assignee cleared" "" (Call GET $t1Path $alice).Json.assignedTo
Check "4c t2 still assigned to erin" $erinId (Call GET $t2Path $alice).Json.assignedTo
Check "4d team A members: 3" 3 (MemberCount "/api/teams/$teamId/members" $alice)
Check "4d P1 members: 2" 2 (MemberCount "/api/projects/$p1Id/members" $alice)
Check "4e carol leaves A again: 404" 404 (Call DELETE "/api/teams/$teamId/members/me" $carol).Status
Check "4f carol can join A again" 201 (Call POST "/api/teams/join" $carol @{ code = $teamCode }).Status

# 5: remove a member (OWNER only)
Check "5  bob (MEMBER) removes erin: 403" 403 (Call DELETE "/api/teams/$teamId/members/$erinId" $bob).Status
Check "5b erin (MEMBER) removes alice: 403" 403 (Call DELETE "/api/teams/$teamId/members/$aliceId" $erin).Status
Check "5c dave (not a member of A) removes erin: 404" 404 (Call DELETE "/api/teams/$teamId/members/$erinId" $dave).Status
Check "5d erin is still a member of A" 200 (Call GET "/api/teams/$teamId" $erin).Status
Check "5d t2 still assigned to erin" $erinId (Call GET $t2Path $alice).Json.assignedTo
Check "6  alice removes a nonexistent user: 404" 404 (Call DELETE "/api/teams/$teamId/members/999999999" $alice).Status
Check "6b nonexistent team: 404" 404 (Call DELETE "/api/teams/999999999/members/$erinId" $alice).Status
Check "6c no token: 401" 401 (Call DELETE "/api/teams/$teamId/members/$erinId" $null).Status
Check "6d alice removes bob (creator of P2): 422" 422 (Call DELETE "/api/teams/$teamId/members/$bobId" $alice).Status
Check "6d bob is still a member of A" 200 (Call GET "/api/teams/$teamId" $bob).Status

$r = Call DELETE "/api/teams/$teamId/members/$erinId" $alice
Check "7  alice removes erin: 204" 204 $r.Status
Check "7  204 has no body" "" $r.Text
Check "7b team A: 404 for erin" 404 (Call GET "/api/teams/$teamId" $erin).Status
Check "7c t2 still exists" 200 (Call GET $t2Path $alice).Status
Check "7c t2 assignee cleared" "" (Call GET $t2Path $alice).Json.assignedTo
Check "7d P1 members: 1" 1 (MemberCount "/api/projects/$p1Id/members" $alice)
Check "7d team A members: 3 (alice, bob, carol)" 3 (MemberCount "/api/teams/$teamId/members" $alice)
Check "7e alice removes erin again: 404" 404 (Call DELETE "/api/teams/$teamId/members/$erinId" $alice).Status

# 8: the sole OWNER removes herself through /members/{userId}
Check "8  alice removes herself (sole OWNER): 422" 422 (Call DELETE "/api/teams/$teamId/members/$aliceId" $alice).Status
Check "8b alice is still a member of A" 200 (Call GET "/api/teams/$teamId" $alice).Status

# 9: team B has two OWNERs and no projects
Check "9  team B members: 2" 2 (MemberCount "/api/teams/$teamBId/members" $alice)
$r = Call DELETE "/api/teams/$teamBId/members/me" $alice
Check "9  alice (one of two OWNERs) leaves B: 204" 204 $r.Status
Check "9b team B: 404 for alice" 404 (Call GET "/api/teams/$teamBId" $alice).Status
Check "9b team B members: 1" 1 (MemberCount "/api/teams/$teamBId/members" $bob)
Check "10 bob (last OWNER, no projects) leaves B: 422" 422 (Call DELETE "/api/teams/$teamBId/members/me" $bob).Status
Check "10b bob removes himself via /members/{userId}: 422" 422 (Call DELETE "/api/teams/$teamBId/members/$bobId" $bob).Status
Check "10c bob is still a member of B" 200 (Call GET "/api/teams/$teamBId" $bob).Status

# 11: another team is not touched
Check "11 team D still exists" 200 (Call GET "/api/teams/$teamDId" $dave).Status
Check "11 PD still exists" 200 (Call GET "/api/projects/$pdId" $dave).Status
Check "11 td still exists" 200 (Call GET $tdPath $dave).Status
Check "11b team D members: 1" 1 (MemberCount "/api/teams/$teamDId/members" $dave)

# 12: users are not deleted
Check "12 carol still exists" 200 (Call GET "/api/users/me" $carol).Status
Check "12 erin still exists" 200 (Call GET "/api/users/me" $erin).Status

# ---- report ----
$results | Format-Table Case, Expected, Actual, Result -AutoSize
$ng = @($results | Where-Object { $_.Result -eq "NG" }).Count
Write-Host "NG: $ng / $($results.Count)"
if ($ng -gt 0) { exit 1 }
