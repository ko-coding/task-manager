# Smoke test for the team delete API:
#   DELETE /api/teams/{teamId} (team delete, OWNER only)
# Usage: start the app, then run
#   powershell -ExecutionPolicy Bypass -File scripts\smoke-teams.ps1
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

function Names($Response) {
    return (@($Response.Json.content | ForEach-Object { $_.name }) -join ",")
}

# ---- setup ----
# Team T:  alice = OWNER, bob = MEMBER, carol = MEMBER
#   project P1 (creator alice, members alice + bob): tasks t1 (assigned to bob), t2 (unassigned)
#   project P2 (creator bob, member bob only):       task  t3 (created by bob, assigned to bob)
# Team D:  dave = OWNER (a different team; must not be touched when T is deleted)
#   project PD (creator dave): task td
# Team T2: alice = OWNER, bob promoted to OWNER (any OWNER can delete the team)
$alice = New-UserToken "alice"
$bob = New-UserToken "bob"
$carol = New-UserToken "carol"
$dave = New-UserToken "dave"
$aliceId = Get-UserId $alice
$bobId = Get-UserId $bob

$team = Call POST "/api/teams" $alice @{ name = "del$suffix" }
Expect "create team T" $team 201
$teamId = $team.Json.team.id
$teamCode = $team.Json.code
Expect "bob joins T" (Call POST "/api/teams/join" $bob @{ code = $teamCode }) 201
Expect "carol joins T" (Call POST "/api/teams/join" $carol @{ code = $teamCode }) 201

$p1 = Call POST "/api/teams/$teamId/projects" $alice @{ name = "P1$suffix" }
Expect "create P1" $p1 201
$p1Id = $p1.Json.id
Expect "alice adds bob to P1" (Call POST "/api/projects/$p1Id/members" $alice @{ userId = $bobId }) 201
$p2 = Call POST "/api/teams/$teamId/projects" $bob @{ name = "P2$suffix" }
Expect "create P2 (by bob)" $p2 201
$p2Id = $p2.Json.id

$t1 = Call POST "/api/projects/$p1Id/tasks" $alice @{ title = "t1"; assignedTo = $bobId }
Expect "create t1" $t1 201
$t2 = Call POST "/api/projects/$p1Id/tasks" $alice @{ title = "t2" }
Expect "create t2" $t2 201
$t3 = Call POST "/api/projects/$p2Id/tasks" $bob @{ title = "t3"; assignedTo = $bobId }
Expect "create t3" $t3 201
$t1Path = "/api/tasks/$($t1.Json.id)"
$t2Path = "/api/tasks/$($t2.Json.id)"
$t3Path = "/api/tasks/$($t3.Json.id)"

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
# 1: state before the delete (so the later 404s are really caused by the delete)
Check "1  before: alice sees team T" 200 (Call GET "/api/teams/$teamId" $alice).Status
Check "1  before: alice sees t1" 200 (Call GET $t1Path $alice).Status
Check "1  before: bob sees t3" 200 (Call GET $t3Path $bob).Status
Check "1  before: t1 is assigned to bob" $bobId (Call GET $t1Path $alice).Json.assignedTo

# 2: a failed delete (403 / 404) must not delete anything
Check "2  bob (MEMBER) deletes T: 403" 403 (Call DELETE "/api/teams/$teamId" $bob).Status
Check "2b carol (MEMBER) deletes T: 403" 403 (Call DELETE "/api/teams/$teamId" $carol).Status
Check "2c dave (not a member of T) deletes T: 404" 404 (Call DELETE "/api/teams/$teamId" $dave).Status
Check "2d nonexistent team: 404" 404 (Call DELETE "/api/teams/999999999" $alice).Status
Check "2e after the failures, team T still exists" 200 (Call GET "/api/teams/$teamId" $alice).Status
Check "2e after the failures, P1 still exists" 200 (Call GET "/api/projects/$p1Id" $alice).Status
Check "2e after the failures, P2 still exists" 200 (Call GET "/api/projects/$p2Id" $bob).Status
Check "2e after the failures, t1 still exists" 200 (Call GET $t1Path $alice).Status
Check "2e after the failures, t3 still exists" 200 (Call GET $t3Path $bob).Status
Check "2e after the failures, t1 is still assigned to bob" $bobId (Call GET $t1Path $alice).Json.assignedTo
Check "2e after the failures, members of T: 3" 3 @((Call GET "/api/teams/$teamId/members" $alice).Json.content).Count

# 3: the OWNER deletes T (tasks with assignees, 2 projects, 3 members): 204 and no 500 from foreign keys
$r = Call DELETE "/api/teams/$teamId" $alice
Check "3  alice (OWNER) deletes T: 204" 204 $r.Status
Check "3  204 has no body" "" $r.Text

# 4: everything under T is gone
Check "4  team T: 404 for alice" 404 (Call GET "/api/teams/$teamId" $alice).Status
Check "4  team T: 404 for bob" 404 (Call GET "/api/teams/$teamId" $bob).Status
Check "4  team T: 404 for carol" 404 (Call GET "/api/teams/$teamId" $carol).Status
Check "4b members of T: 404" 404 (Call GET "/api/teams/$teamId/members" $alice).Status
Check "4c P1: 404 for alice" 404 (Call GET "/api/projects/$p1Id" $alice).Status
Check "4c P1: 404 for bob" 404 (Call GET "/api/projects/$p1Id" $bob).Status
Check "4c P2: 404 for bob" 404 (Call GET "/api/projects/$p2Id" $bob).Status
Check "4d t1: 404 for alice" 404 (Call GET $t1Path $alice).Status
Check "4d t2: 404 for alice" 404 (Call GET $t2Path $alice).Status
Check "4d t3: 404 for bob" 404 (Call GET $t3Path $bob).Status
Check "4e alice's team list has no team T" "" (Names (Call GET "/api/teams?keyword=del$suffix" $alice))
Check "4e bob's team list has no team T" "" (Names (Call GET "/api/teams?keyword=del$suffix" $bob))
Check "4f alice's project list has no P1 / P2" "" (Names (Call GET "/api/projects?keyword=$suffix" $alice))
Check "4f bob's project list has no P1 / P2" "" (Names (Call GET "/api/projects?keyword=$suffix" $bob))

# 5: the team row itself is gone (the team code no longer works)
$r = Call POST "/api/teams/join" $carol @{ code = $teamCode }
Check "5  joining T with its old code: 404" 404 $r.Status

# 6: deleting again
Check "6  alice deletes T again: 404" 404 (Call DELETE "/api/teams/$teamId" $alice).Status

# 7: the users are not deleted
Check "7  alice still exists" 200 (Call GET "/api/users/me" $alice).Status
Check "7  bob still exists" 200 (Call GET "/api/users/me" $bob).Status
$r = Call POST "/api/teams" $alice @{ name = "after$suffix" }
Check "7b alice can create a new team after the delete" 201 $r.Status

# 8: another team is not touched
Check "8  team D still exists" 200 (Call GET "/api/teams/$teamDId" $dave).Status
Check "8  PD still exists" 200 (Call GET "/api/projects/$pdId" $dave).Status
Check "8  td still exists" 200 (Call GET $tdPath $dave).Status
Check "8b team D members: 1" 1 @((Call GET "/api/teams/$teamDId/members" $dave).Json.content).Count

# 9: a second OWNER (promoted from MEMBER) can delete the team too
$t2Team = Call POST "/api/teams" $alice @{ name = "second$suffix" }
Expect "create team T2" $t2Team 201
$t2Id = $t2Team.Json.team.id
Expect "bob joins T2" (Call POST "/api/teams/join" $bob @{ code = $t2Team.Json.code }) 201
Expect "alice promotes bob in T2" (Call PATCH "/api/teams/$t2Id/members/$bobId/role" $alice @{ role = "OWNER" }) 200
$r = Call DELETE "/api/teams/$t2Id" $bob
Check "9  bob (promoted OWNER) deletes T2: 204" 204 $r.Status
Check "9b T2: 404 for alice" 404 (Call GET "/api/teams/$t2Id" $alice).Status

# ---- report ----
$results | Format-Table Case, Expected, Actual, Result -AutoSize
$ng = @($results | Where-Object { $_.Result -eq "NG" }).Count
Write-Host "NG: $ng / $($results.Count)"
if ($ng -gt 0) { exit 1 }
