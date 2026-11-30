# Smoke test for task APIs:
#   POST /api/projects/{projectId}/tasks (create task)
#   GET  /api/tasks/{taskId}             (task detail)
#   GET  /api/projects/{projectId}/tasks (task list)
#   PATCH /api/tasks/{taskId}            (task update)
#   PATCH /api/tasks/{taskId}/status     (task status update)
#   DELETE /api/tasks/{taskId}           (task delete)
# Usage: start the app, then run
#   powershell -ExecutionPolicy Bypass -File scripts\smoke-tasks.ps1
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
# bob:   MEMBER of team T, member of P
# carol: MEMBER of team T, NOT a member of P
# dave:  in a different team (not in T)
$alice = New-UserToken "alice"
$bob = New-UserToken "bob"
$carol = New-UserToken "carol"
$dave = New-UserToken "dave"
$aliceId = Get-UserId $alice
$bobId = Get-UserId $bob
$carolId = Get-UserId $carol
$daveId = Get-UserId $dave

$team = Call POST "/api/teams" $alice @{ name = "smoke$suffix" }
Expect "create team" $team 201
$teamId = $team.Json.team.id
Expect "bob joins" (Call POST "/api/teams/join" $bob @{ code = $team.Json.code }) 201
Expect "carol joins" (Call POST "/api/teams/join" $carol @{ code = $team.Json.code }) 201
Expect "dave creates his own team" (Call POST "/api/teams" $dave @{ name = "other$suffix" }) 201

$project = Call POST "/api/teams/$teamId/projects" $alice @{ name = "P$suffix" }
Expect "create project" $project 201
$projectId = $project.Json.id
Expect "alice adds bob" (Call POST "/api/projects/$projectId/members" $alice @{ userId = $bobId }) 201

$path = "/api/projects/$projectId/tasks"

# ---- cases ----
$r = Call POST $path $alice @{ title = "t1" }
Check "1  title only: status" 201 $r.Status
Check "1  title only: title" "t1" $r.Json.title
Check "1  title only: status field is TODO" "TODO" $r.Json.status
Check "1  title only: assignedTo is null" $null $r.Json.assignedTo
Check "1  title only: description is null" $null $r.Json.description
Check "1  title only: createdBy is alice" $aliceId $r.Json.createdBy
Check "1  title only: projectId" $projectId $r.Json.projectId
Check "1  title only: id not null" "True" ($null -ne $r.Json.id)
Check "1  title only: createdAt not null" "True" ($null -ne $r.Json.createdAt)
Check "1  title only: updatedAt not null" "True" ($null -ne $r.Json.updatedAt)
Write-Host "case 1 body: $($r.Text)"

$r = Call POST $path $alice @{ title = "t2"; description = "desc"; dueDate = "2026-12-01"; assignedTo = $aliceId }
Check "2  all fields: status" 201 $r.Status
Check "2  all fields: description" "desc" $r.Json.description
Check "2  all fields: dueDate (raw text, no time part)" "True" ($r.Text -match '"dueDate":"2026-12-01"')
Check "2  all fields: assignedTo is alice" $aliceId $r.Json.assignedTo
Check "2  all fields: status field is TODO" "TODO" $r.Json.status

$r = Call POST $path $alice @{ title = "t3"; assignedTo = $bobId }
Check "3  assign to bob (member): status" 201 $r.Status
Check "3  assign to bob: assignedTo" $bobId $r.Json.assignedTo

$r = Call POST $path $bob @{ title = "t3b" }
Check "3b bob (member, not creator of P) creates: 201" 201 $r.Status
Check "3b createdBy is bob (not the project creator)" $bobId $r.Json.createdBy

$r = Call POST $path $alice $null '{"title":"t3c","assignedTo":null}'
Check "3c explicit null assignedTo: 201" 201 $r.Status
Check "3c explicit null assignedTo: assignedTo is null" $null $r.Json.assignedTo

$other = Call POST $path $alice @{ title = "t4"; assignedTo = $carolId }
Check "4  assign to carol (team member, not in P): 422" 422 $other.Status
$otherTeam = Call POST $path $alice @{ title = "t4b"; assignedTo = $daveId }
Check "4b assign to dave (other team): 422" 422 $otherTeam.Status
$none = Call POST $path $alice @{ title = "t5"; assignedTo = 999999999 }
Check "5  assign to nonexistent user: 422" 422 $none.Status
Check "5b same message for all three" "True" (($other.Json.message -eq $none.Json.message) -and ($otherTeam.Json.message -eq $none.Json.message))
Write-Host "case 4/5 message: $($none.Json.message)"

$nm = Call POST $path $carol @{ title = "t6" }
Check "6  carol (not a member of P) creates: 404" 404 $nm.Status
$np = Call POST "/api/projects/999999999/tasks" $alice @{ title = "t7" }
Check "7  nonexistent project: 404" 404 $np.Status
Check "7b same message for 6 and 7" "True" ($nm.Json.message -eq $np.Json.message)
Write-Host "case 6/7 message: $($np.Json.message)"

$bad = Call POST "/api/projects/999999999/tasks" $carol @{ title = "t7c"; assignedTo = $carolId }
Check "7c non-member + invalid assignedTo: 404 (membership checked first)" 404 $bad.Status

Check "8  title empty: 400" 400 (Call POST $path $alice @{ title = "" }).Status
Check "8b title blank: 400" 400 (Call POST $path $alice @{ title = "   " }).Status
Check "8c title missing ({}): 400" 400 (Call POST $path $alice @{}).Status
Check "8d title 128 chars: 201" 201 (Call POST $path $alice @{ title = ("a" * 128) }).Status
Check "8e title 129 chars: 400" 400 (Call POST $path $alice @{ title = ("a" * 129) }).Status
Check "8f description 255 chars: 201" 201 (Call POST $path $alice @{ title = "t8f"; description = ("d" * 255) }).Status
Check "8g description 256 chars: 400" 400 (Call POST $path $alice @{ title = "t8g"; description = ("d" * 256) }).Status
Check "9  dueDate invalid string: 400" 400 (Call POST $path $alice $null '{"title":"t9","dueDate":"abc"}').Status
$r = Call POST $path $alice $null '{"title":"t9b","dueDate":"2026-12-01T10:00:00"}'
Check "9b dueDate with time part is accepted (lenient): 201" 201 $r.Status
Check "9b the time part is dropped (raw text)" "True" ($r.Text -match '"dueDate":"2026-12-01"')
Check "9c assignedTo is a string: 400" 400 (Call POST $path $alice $null '{"title":"t9c","assignedTo":"abc"}').Status
Check "9d status in the body is ignored: 201 and TODO" "TODO" (Call POST $path $alice $null '{"title":"t9d","status":"DONE"}').Json.status
Check "10 no token: 401" 401 (Call POST $path $null @{ title = "t10" }).Status

# ---- task detail: GET /api/tasks/{taskId} ----
$task = Call POST $path $alice @{ title = "detail"; description = "desc"; dueDate = "2026-12-01"; assignedTo = $bobId }
Expect "create task for detail cases" $task 201
$taskId = $task.Json.id
$detailPath = "/api/tasks/$taskId"

$r = Call GET $detailPath $alice
Check "11  alice (creator) gets detail: 200" 200 $r.Status
Check "11  detail: id" $taskId $r.Json.id
Check "11  detail: projectId" $projectId $r.Json.projectId
Check "11  detail: createdBy is alice" $aliceId $r.Json.createdBy
Check "11  detail: assignedTo is bob" $bobId $r.Json.assignedTo
Check "11  detail: title" "detail" $r.Json.title
Check "11  detail: description" "desc" $r.Json.description
Check "11  detail: status is TODO" "TODO" $r.Json.status
Check "11  detail: dueDate (raw text)" "True" ($r.Text -match '"dueDate":"2026-12-01"')
# The DB (TIMESTAMPTZ) keeps microseconds only, so compare down to milliseconds.
$ms = '^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?).*$'
Check "11  detail: createdAt same as create response (to ms)" ("$($task.Json.createdAt)" -replace $ms, '$1') ("$($r.Json.createdAt)" -replace $ms, '$1')
Write-Host "case 11 body: $($r.Text)"

$r = Call GET $detailPath $bob
Check "11b bob (member, not creator) gets detail: 200" 200 $r.Status

$nm = Call GET $detailPath $carol
Check "12  carol (not a member of P): 404" 404 $nm.Status
$od = Call GET $detailPath $dave
Check "12b dave (other team): 404" 404 $od.Status
$nx = Call GET "/api/tasks/999999999" $alice
Check "13  nonexistent taskId: 404" 404 $nx.Status
Check "13b same message for 12, 12b and 13" "True" (($nm.Json.message -eq $nx.Json.message) -and ($od.Json.message -eq $nx.Json.message))
Write-Host "case 12/13 message: $($nx.Json.message)"

Check "14  no token: 401" 401 (Call GET $detailPath $null).Status

# 15 is an observation, not a check: write your prediction first, then compare with this output.
$bad = Call GET "/api/tasks/abc" $alice
Write-Host "case 15 (/api/tasks/abc) status: $($bad.Status), body: $($bad.Text)"

# ---- task list: GET /api/projects/{projectId}/tasks ----
# A fresh project, so that counts and orders below are exact.
# Tasks are created in this order (so createdAt: t1 < t2 < t3 < t4 < t5):
#   t1  "Alpha one"   assignedTo bob    dueDate 2026-01-10
#   t2  "alpha_two"   assignedTo alice  dueDate 2026-01-20
#   t3  "Beta 100%"   (none)            (none)
#   t4  "Gamma"       assignedTo bob    dueDate 2026-02-01
#   t5  "Delta"       (none)            dueDate 2026-01-20
function Titles($Response) {
    return (@($Response.Json.content | ForEach-Object { $_.title }) -join ",")
}

$project2 = Call POST "/api/teams/$teamId/projects" $alice @{ name = "L$suffix" }
Expect "create project for list cases" $project2 201
$listProjectId = $project2.Json.id
Expect "alice adds bob to the list project" (Call POST "/api/projects/$listProjectId/members" $alice @{ userId = $bobId }) 201
$listPath = "/api/projects/$listProjectId/tasks"

Expect "create t1" (Call POST $listPath $alice @{ title = "Alpha one"; assignedTo = $bobId; dueDate = "2026-01-10" }) 201
Expect "create t2" (Call POST $listPath $alice @{ title = "alpha_two"; assignedTo = $aliceId; dueDate = "2026-01-20" }) 201
Expect "create t3" (Call POST $listPath $alice @{ title = "Beta 100%" }) 201
Expect "create t4" (Call POST $listPath $alice @{ title = "Gamma"; assignedTo = $bobId; dueDate = "2026-02-01" }) 201
Expect "create t5" (Call POST $listPath $alice @{ title = "Delta"; dueDate = "2026-01-20" }) 201

# default order: createdAt desc, id asc
$r = Call GET $listPath $alice
Check "16  alice lists: 200" 200 $r.Status
Check "16  totalElements is 5 (tasks of the other project are not mixed in)" 5 $r.Json.page.totalElements
Check "16  default order is createdAt desc" "Delta,Gamma,Beta 100%,alpha_two,Alpha one" (Titles $r)
Check "16  item has all fields" "True" (($r.Text -match '"assignedTo"') -and ($r.Text -match '"dueDate"') -and ($r.Text -match '"updatedAt"'))
Write-Host "case 16 body: $($r.Text)"
Check "16b bob (member, not creator): 200" 200 (Call GET $listPath $bob).Status

# permissions
$nm = Call GET $listPath $carol
Check "17  carol (not a member of P): 404" 404 $nm.Status
Check "17b dave (other team): 404" 404 (Call GET $listPath $dave).Status
$nx = Call GET "/api/projects/999999999/tasks" $alice
Check "17c nonexistent project: 404" 404 $nx.Status
Check "17d same message for 17 and 17c" "True" ($nm.Json.message -eq $nx.Json.message)
Write-Host "case 17 message: $($nx.Json.message)"
Check "17e no token: 401" 401 (Call GET $listPath $null).Status
Check "17f non-member + invalid sort: 404 (membership checked first)" 404 (Call GET "${listPath}?sort=foo" $carol).Status
Check "17g non-member + dueDateFrom after dueDateTo: 404" 404 (Call GET "${listPath}?dueDateFrom=2026-02-01&dueDateTo=2026-01-01" $carol).Status

# sort
Check "18  sort=createdAt,asc" "Alpha one,alpha_two,Beta 100%,Gamma,Delta" (Titles (Call GET "${listPath}?sort=createdAt,asc" $alice))
Check "18b sort=dueDate,asc (null last, ties by id asc)" "Alpha one,alpha_two,Delta,Gamma,Beta 100%" (Titles (Call GET "${listPath}?sort=dueDate,asc" $alice))
Check "18c sort=dueDate,desc (null STILL last, ties by id asc)" "Gamma,alpha_two,Delta,Alpha one,Beta 100%" (Titles (Call GET "${listPath}?sort=dueDate,desc" $alice))
Check "18d sort=title: 400 (not allowed)" 400 (Call GET "${listPath}?sort=title" $alice).Status
Check "18e sort=status: 400 (not allowed)" 400 (Call GET "${listPath}?sort=status" $alice).Status

# filters: status (only TODO exists until the status-update API is built)
Check "19  status=TODO: totalElements" 5 (Call GET "${listPath}?status=TODO" $alice).Json.page.totalElements
Check "19b status=DONE: totalElements" 0 (Call GET "${listPath}?status=DONE" $alice).Json.page.totalElements
Check "19c status=DONE: 200" 200 (Call GET "${listPath}?status=DONE" $alice).Status

# filters: assignedTo
Check "20  assignedTo=bob" "Gamma,Alpha one" (Titles (Call GET "${listPath}?assignedTo=$bobId" $alice))
Check "20b assignedTo=alice" "alpha_two" (Titles (Call GET "${listPath}?assignedTo=$aliceId" $alice))
Check "20c assignedTo=carol (not a member): 200 and empty" 0 (Call GET "${listPath}?assignedTo=$carolId" $alice).Json.page.totalElements

# filters: keyword (title, case-insensitive, % and _ are escaped)
Check "21  keyword=alpha (case-insensitive)" "alpha_two,Alpha one" (Titles (Call GET "${listPath}?keyword=alpha" $alice))
Check "21b keyword=ALPHA" "alpha_two,Alpha one" (Titles (Call GET "${listPath}?keyword=ALPHA" $alice))
Check "21c keyword=_ (escaped: only the title with an underscore)" "alpha_two" (Titles (Call GET "${listPath}?keyword=_" $alice))
Check "21d keyword=%25 (escaped: only the title with a percent)" "Beta 100%" (Titles (Call GET "${listPath}?keyword=%25" $alice))
Check "21e keyword=zzz" 0 (Call GET "${listPath}?keyword=zzz" $alice).Json.page.totalElements
Check "21f keyword= (empty): all" 5 (Call GET "${listPath}?keyword=" $alice).Json.page.totalElements

# filters: dueDateFrom / dueDateTo (inclusive; tasks without dueDate are excluded when a range is given)
Check "22  dueDateFrom=2026-01-20" "Delta,Gamma,alpha_two" (Titles (Call GET "${listPath}?dueDateFrom=2026-01-20" $alice))
Check "22b dueDateTo=2026-01-20" "Delta,alpha_two,Alpha one" (Titles (Call GET "${listPath}?dueDateTo=2026-01-20" $alice))
Check "22c from=to=2026-01-20 (both ends included)" "Delta,alpha_two" (Titles (Call GET "${listPath}?dueDateFrom=2026-01-20&dueDateTo=2026-01-20" $alice))
$rg = Call GET "${listPath}?dueDateFrom=2026-02-01&dueDateTo=2026-01-01" $alice
Check "22d from after to: 400" 400 $rg.Status
Check "22e from after to: ErrorResponse message" "True" ($null -ne $rg.Json.message)
Write-Host "case 22d body: $($rg.Text)"

# filters combined
Check "23  assignedTo=bob + keyword=alpha" "Alpha one" (Titles (Call GET "${listPath}?assignedTo=$bobId&keyword=alpha" $alice))
Check "23b assignedTo=bob + dueDateFrom=2026-02-01" "Gamma" (Titles (Call GET "${listPath}?assignedTo=$bobId&dueDateFrom=2026-02-01" $alice))
Check "23c status=TODO + assignedTo=bob + sort=dueDate,desc" "Gamma,Alpha one" (Titles (Call GET "${listPath}?status=TODO&assignedTo=$bobId&sort=dueDate,desc" $alice))

# paging
$p0 = Call GET "${listPath}?size=2&page=0" $alice
Check "24  size=2&page=0: items" "Delta,Gamma" (Titles $p0)
Check "24  size=2&page=0: totalElements" 5 $p0.Json.page.totalElements
Check "24  size=2&page=0: totalPages" 3 $p0.Json.page.totalPages
Check "24b size=2&page=2: last page has 1 item" "Alpha one" (Titles (Call GET "${listPath}?size=2&page=2" $alice))
Check "24c size=5000: page.size capped" 100 (Call GET "${listPath}?size=5000" $alice).Json.page.size

# 25 is an observation, not a check: write your prediction first, then compare with this output.
$bs = Call GET "${listPath}?status=abc" $alice
Write-Host "case 25 (status=abc) status: $($bs.Status), body: $($bs.Text)"
$bd = Call GET "${listPath}?dueDateFrom=abc" $alice
Write-Host "case 25b (dueDateFrom=abc) status: $($bd.Status), body: $($bd.Text)"

# ---- task update: PATCH /api/tasks/{taskId} ----
# Uses project P (alice = project creator, bob = member, carol = not a member, dave = other team).
# Task $updTask is created by alice. The state changes step by step:
#   initial: title "upd"  description "desc"   dueDate 2026-12-01  assignedTo bob
#   case 26: title "upd2"
#   case 27: title "upd3" description "desc3"  dueDate 2026-12-31  assignedTo alice
#   case 28: description null, dueDate null, assignedTo null
#   case 30: assignedTo bob, description "desc4"
$updTask = Call POST $path $alice @{ title = "upd"; description = "desc"; dueDate = "2026-12-01"; assignedTo = $bobId }
Expect "create task for update cases" $updTask 201
$updPath = "/api/tasks/$($updTask.Json.id)"

# 26: only the given field changes (omitted fields stay)
$r = Call PATCH $updPath $alice @{ title = "upd2" }
Check "26  title only: 200" 200 $r.Status
Check "26  title changed" "upd2" $r.Json.title
Check "26  description unchanged (omitted)" "desc" $r.Json.description
Check "26  dueDate unchanged (omitted)" "True" ($r.Text -match '"dueDate":"2026-12-01"')
Check "26  assignedTo unchanged (omitted)" $bobId $r.Json.assignedTo
Check "26  status still TODO" "TODO" $r.Json.status
Check "26  createdBy unchanged" $aliceId $r.Json.createdBy
Check "26  id unchanged" $updTask.Json.id $r.Json.id
$g = Call GET $updPath $alice
Check "26b persisted in DB (GET shows the new title)" "upd2" $g.Json.title
Check "26b persisted in DB (GET shows description unchanged)" "desc" $g.Json.description
Check "26b GET: updatedAt is later than createdAt" "True" ("$($g.Json.updatedAt)" -ne "$($g.Json.createdAt)")
Check "26b PATCH response updatedAt is the same as GET updatedAt (to ms)" ("$($g.Json.updatedAt)" -replace $ms, '$1') ("$($r.Json.updatedAt)" -replace $ms, '$1')
Write-Host "case 26 body: $($r.Text)"

# 27: all fields at once (this also checks the JSON key name assignedTo is bound)
$r = Call PATCH $updPath $alice @{ title = "upd3"; description = "desc3"; dueDate = "2026-12-31"; assignedTo = $aliceId }
Check "27  all fields: 200" 200 $r.Status
Check "27  title" "upd3" $r.Json.title
Check "27  description" "desc3" $r.Json.description
Check "27  dueDate (raw text)" "True" ($r.Text -match '"dueDate":"2026-12-31"')
Check "27  assignedTo is alice" $aliceId $r.Json.assignedTo
$g = Call GET $updPath $alice
Check "27b persisted: assignedTo" $aliceId $g.Json.assignedTo
Check "27b persisted: description" "desc3" $g.Json.description

# 28: explicit null clears description / dueDate / assignedTo (title is kept)
$r = Call PATCH $updPath $alice $null '{"description":null,"dueDate":null,"assignedTo":null}'
Check "28  explicit nulls: 200" 200 $r.Status
Check "28  description is null" $null $r.Json.description
Check "28  dueDate is null" $null $r.Json.dueDate
Check "28  assignedTo is null (unassigned)" $null $r.Json.assignedTo
Check "28  title kept" "upd3" $r.Json.title
$g = Call GET $updPath $alice
Check "28b persisted: description null" $null $g.Json.description
Check "28b persisted: dueDate null" $null $g.Json.dueDate
Check "28b persisted: assignedTo null" $null $g.Json.assignedTo

# 29: {} changes nothing
$r = Call PATCH $updPath $alice @{}
Check "29  {}: 200" 200 $r.Status
Check "29  {}: title unchanged" "upd3" $r.Json.title
Check "29  {}: assignedTo still null" $null $r.Json.assignedTo

# 30: assign to a member (from null), and set a description again (it was cleared in 28)
$r = Call PATCH $updPath $alice @{ assignedTo = $bobId; description = "desc4" }
Check "30  assign to bob: 200" 200 $r.Status
Check "30  assignedTo is bob" $bobId $r.Json.assignedTo
Check "30  description set again" "desc4" $r.Json.description
Check "30  title unchanged" "upd3" $r.Json.title

# 31: validation errors (400). The task must not change.
$r = Call PATCH $updPath $alice $null '{"title":null}'
Check "31  title null: 400" 400 $r.Status
Check "31  title null: ErrorResponse message" "True" ($null -ne $r.Json.message)
Write-Host "case 31 body: $($r.Text)"
Check "31b title empty: 400" 400 (Call PATCH $updPath $alice @{ title = "" }).Status
Check "31c title blank: 400" 400 (Call PATCH $updPath $alice @{ title = "   " }).Status
Check "31d title 129 chars: 400" 400 (Call PATCH $updPath $alice @{ title = ("a" * 129) }).Status
Check "31e description 256 chars: 400" 400 (Call PATCH $updPath $alice @{ description = ("d" * 256) }).Status
Check "31f dueDate invalid string: 400" 400 (Call PATCH $updPath $alice $null '{"dueDate":"abc"}').Status
Check "31g assignedTo is a string: 400" 400 (Call PATCH $updPath $alice $null '{"assignedTo":"abc"}').Status

# 32: assignedTo must be a member of the project (422, same message everywhere)
$m1 = Call PATCH $updPath $alice @{ assignedTo = $carolId }
Check "32  assign to carol (team member, not in P): 422" 422 $m1.Status
$m2 = Call PATCH $updPath $alice @{ assignedTo = $daveId }
Check "32b assign to dave (other team): 422" 422 $m2.Status
$m3 = Call PATCH $updPath $alice @{ assignedTo = 999999999 }
Check "32c assign to nonexistent user: 422" 422 $m3.Status
Check "32d same message for the three" "True" (($m1.Json.message -eq $m3.Json.message) -and ($m2.Json.message -eq $m3.Json.message))
Check "32e same message as task creation (case 5)" "True" ($m3.Json.message -eq $none.Json.message)
Write-Host "case 32 message: $($m3.Json.message)"
$m4 = Call PATCH $updPath $alice @{ title = "must not apply"; assignedTo = $carolId }
Check "32f title + invalid assignedTo: 422" 422 $m4.Status

# 33: permissions. A task created by bob, to see "project creator is not task creator".
$bobTask = Call POST $path $bob @{ title = "bobs task" }
Expect "bob creates a task" $bobTask 201
$bobTaskPath = "/api/tasks/$($bobTask.Json.id)"

$f1 = Call PATCH $updPath $bob @{ title = "by bob" }
Check "33  bob (member, not creator of the task): 403" 403 $f1.Status
Check "33  403 has an ErrorResponse message" "True" ($null -ne $f1.Json.message)
Write-Host "case 33 message: $($f1.Json.message)"
Check "33b alice (project creator, not task creator): 403" 403 (Call PATCH $bobTaskPath $alice @{ title = "by alice" }).Status
Check "33c bob (creator of his own task): 200" 200 (Call PATCH $bobTaskPath $bob @{ title = "bobs task 2" }).Status
$g = Call GET $bobTaskPath $bob
Check "33c bob's change persisted" "bobs task 2" $g.Json.title
Check "33c createdBy still bob" $bobId $g.Json.createdBy

$n1 = Call PATCH $updPath $carol @{ title = "by carol" }
Check "34  carol (not a member of P): 404" 404 $n1.Status
$n2 = Call PATCH $updPath $dave @{ title = "by dave" }
Check "34b dave (other team): 404" 404 $n2.Status
$n3 = Call PATCH "/api/tasks/999999999" $alice @{ title = "x" }
Check "34c nonexistent taskId: 404" 404 $n3.Status
Check "34d same message for 34, 34b and 34c" "True" (($n1.Json.message -eq $n3.Json.message) -and ($n2.Json.message -eq $n3.Json.message))
Write-Host "case 34 message: $($n3.Json.message)"
Check "34e no token: 401" 401 (Call PATCH $updPath $null @{ title = "x" }).Status

# 35: order of checks: 404 (not a member) -> 403 (not the creator) -> 422 (assignedTo)
# Bean Validation (@Valid on title: null / blank / too long) runs in the controller, BEFORE the service,
# so those 400s come before the 404 / 403 checks. This is accepted (it does not reveal whether the task exists).
Check "35  carol + title null: 400 (@Valid runs before the membership check)" 400 (Call PATCH $updPath $carol $null '{"title":null}').Status
Check "35b bob (not creator) + title null: 400 (@Valid runs before the creator check)" 400 (Call PATCH $updPath $bob $null '{"title":null}').Status
Check "35c bob (not creator) + invalid assignedTo: 403 (creator before 422)" 403 (Call PATCH $updPath $bob @{ assignedTo = $carolId }).Status
$both = '{"title":null,"assignedTo":' + $carolId + '}'
Check "35d alice + title null + invalid assignedTo: 400 (400 before 422)" 400 (Call PATCH $updPath $alice $null $both).Status

# 36: after all the failures above, nothing was changed
$g = Call GET $updPath $alice
Check "36  title unchanged after failures" "upd3" $g.Json.title
Check "36  description unchanged after failures" "desc4" $g.Json.description
Check "36  assignedTo unchanged after failures" $bobId $g.Json.assignedTo

# 37: boundary values and ignored fields (these change the task, so they come last)
Check "37  title 128 chars: 200" 200 (Call PATCH $updPath $alice @{ title = ("a" * 128) }).Status
Check "37b description 255 chars: 200" 200 (Call PATCH $updPath $alice @{ description = ("d" * 255) }).Status
$r = Call PATCH $updPath $alice $null '{"status":"DONE"}'
Check "37c status in the body is ignored: 200 and still TODO" "TODO" $r.Json.status
$r = Call PATCH $updPath $alice $null '{"createdBy":999,"projectId":999,"id":999}'
Check "37d createdBy / projectId / id in the body are ignored: 200" 200 $r.Status
Check "37d createdBy unchanged" $aliceId $r.Json.createdBy
Check "37d projectId unchanged" $projectId $r.Json.projectId
Check "37d id unchanged" $updTask.Json.id $r.Json.id

# ---- task status update: PATCH /api/tasks/{taskId}/status ----
# Uses project P (alice = project creator, bob = member, carol = not a member, dave = other team).
# Allowed: the task creator, or the assignee. If there is no assignee, only the creator.
# Tasks (all created by alice):
#   $stTask   "st-assigned"  assignedTo bob    (creator + assignee cases, no transition limits)
#   $stNoAsg  "st-unassigned" no assignee       (only the creator may change it)
#   $stSelf   "st-self"      assignedTo alice  (bob is neither creator nor assignee)
$stTask = Call POST $path $alice @{ title = "st-assigned"; assignedTo = $bobId }
Expect "create task for status cases (assigned to bob)" $stTask 201
$stNoAsg = Call POST $path $alice @{ title = "st-unassigned" }
Expect "create task for status cases (no assignee)" $stNoAsg 201
$stSelf = Call POST $path $alice @{ title = "st-self"; assignedTo = $aliceId }
Expect "create task for status cases (assigned to alice)" $stSelf 201
$stPath = "/api/tasks/$($stTask.Json.id)/status"
$stNoAsgPath = "/api/tasks/$($stNoAsg.Json.id)/status"
$stSelfPath = "/api/tasks/$($stSelf.Json.id)/status"
$stTaskGet = "/api/tasks/$($stTask.Json.id)"
$stSelfGet = "/api/tasks/$($stSelf.Json.id)"

# 38: the creator changes the status (the creator is not the assignee here)
$r = Call PATCH $stPath $alice @{ status = "IN_PROGRESS" }
Check "38  creator alice: 200" 200 $r.Status
Check "38  status is IN_PROGRESS" "IN_PROGRESS" $r.Json.status
Check "38  title unchanged" "st-assigned" $r.Json.title
Check "38  assignedTo unchanged" $bobId $r.Json.assignedTo
Check "38  createdBy unchanged" $aliceId $r.Json.createdBy
Check "38  id unchanged" $stTask.Json.id $r.Json.id
$g = Call GET $stTaskGet $alice
Check "38b persisted in DB (GET shows IN_PROGRESS)" "IN_PROGRESS" $g.Json.status
Check "38b PATCH response updatedAt is the same as GET updatedAt (to ms)" ("$($g.Json.updatedAt)" -replace $ms, '$1') ("$($r.Json.updatedAt)" -replace $ms, '$1')
Check "38b updatedAt is later than the one at creation" "True" ("$($r.Json.updatedAt)" -ne "$($stTask.Json.updatedAt)")
Write-Host "case 38 body: $($r.Text)"

# 39: the assignee (not the creator) changes the status
$r = Call PATCH $stPath $bob @{ status = "DONE" }
Check "39  assignee bob (not creator): 200" 200 $r.Status
Check "39  status is DONE" "DONE" $r.Json.status
Check "39b persisted in DB (GET shows DONE)" "DONE" (Call GET $stTaskGet $bob).Json.status

# 40: no transition limits (DONE -> TODO is allowed, same value is allowed)
$r = Call PATCH $stPath $alice @{ status = "TODO" }
Check "40  DONE -> TODO: 200" 200 $r.Status
Check "40  status is TODO" "TODO" $r.Json.status
$r = Call PATCH $stPath $bob @{ status = "TODO" }
Check "40b TODO -> TODO (same value): 200" 200 $r.Status
Check "40b status is still TODO" "TODO" $r.Json.status

# 41: no assignee -> only the creator. Assignee set -> a third member is rejected.
$f1 = Call PATCH $stNoAsgPath $bob @{ status = "DONE" }
Check "41  no assignee, bob (member, not creator): 403" 403 $f1.Status
Check "41  403 has an ErrorResponse message" "True" ($null -ne $f1.Json.message)
Write-Host "case 41 message: $($f1.Json.message)"
$f2 = Call PATCH $stSelfPath $bob @{ status = "DONE" }
Check "41b assignee is alice, bob (neither creator nor assignee): 403" 403 $f2.Status
Check "41c same message for 41 and 41b" "True" ($f1.Json.message -eq $f2.Json.message)
Check "41d no assignee, creator alice: 200" 200 (Call PATCH $stNoAsgPath $alice @{ status = "IN_PROGRESS" }).Status
Check "41d no assignee, creator alice: persisted" "IN_PROGRESS" (Call GET "/api/tasks/$($stNoAsg.Json.id)" $alice).Json.status

# 42: 404 (not a member / other team / nonexistent), same message; no token is 401
$n1 = Call PATCH $stPath $carol @{ status = "DONE" }
Check "42  carol (not a member of P): 404" 404 $n1.Status
$n2 = Call PATCH $stPath $dave @{ status = "DONE" }
Check "42b dave (other team): 404" 404 $n2.Status
$n3 = Call PATCH "/api/tasks/999999999/status" $alice @{ status = "DONE" }
Check "42c nonexistent taskId: 404" 404 $n3.Status
Check "42d same message for 42, 42b and 42c" "True" (($n1.Json.message -eq $n3.Json.message) -and ($n2.Json.message -eq $n3.Json.message))
Check "42e same message as task update (case 34)" "True" ($n3.Json.message -eq (Call PATCH "/api/tasks/999999999" $alice @{ title = "x" }).Json.message)
Check "42f no token: 401" 401 (Call PATCH $stPath $null @{ status = "DONE" }).Status
Check "42g taskId is not a number: 400" 400 (Call PATCH "/api/tasks/abc/status" $alice @{ status = "DONE" }).Status

# 43: invalid request body. @Valid and JSON parsing run BEFORE the service, so these 400s come
# before the 404 / 403 checks (same as task update, case 35).
Check "43  status DOING (not a TaskStatus value): 400" 400 (Call PATCH $stPath $alice $null '{"status":"DOING"}').Status
Check "43b status null: 400" 400 (Call PATCH $stPath $alice $null '{"status":null}').Status
Check "43b empty object (status omitted): 400" 400 (Call PATCH $stPath $alice @{}).Status
Check "43c carol (not a member) + invalid status: 400 (400 before 404)" 400 (Call PATCH $stPath $carol $null '{"status":"DOING"}').Status
Check "43d bob on st-self (not allowed) + status null: 400 (400 before 403)" 400 (Call PATCH $stSelfPath $bob $null '{"status":null}').Status
Check "43e malformed JSON: 400" 400 (Call PATCH $stPath $alice $null '{"status":').Status

# 44: after all the failures above, st-self is unchanged
Check "44  st-self still TODO after the 403 / 400 attempts" "TODO" (Call GET $stSelfGet $alice).Json.status

# 45: only status changes (other fields in the body are ignored)
$r = Call PATCH $stPath $alice $null '{"status":"DONE","title":"hacked","assignedTo":null}'
Check "45  status + other fields: 200" 200 $r.Status
Check "45  status is DONE" "DONE" $r.Json.status
Check "45  title ignored" "st-assigned" $r.Json.title
Check "45  assignedTo ignored" $bobId $r.Json.assignedTo

# 46: the new status is visible in the list filter (only st-assigned is DONE in P now)
Check "46  list status=DONE shows st-assigned only" "st-assigned" (Titles (Call GET "${path}?status=DONE" $alice))

# ---- task delete cases (DELETE /api/tasks/{taskId}) ----
# A separate project D (alice = creator, bob = member) so the list shows exactly what is left.
$delProject = Call POST "/api/teams/$teamId/projects" $alice @{ name = "D$suffix" }
Expect "create project for delete cases" $delProject 201
$delProjectId = $delProject.Json.id
Expect "alice adds bob to the delete project" (Call POST "/api/projects/$delProjectId/members" $alice @{ userId = $bobId }) 201
$delPath = "/api/projects/$delProjectId/tasks"

$dlA = Call POST $delPath $alice @{ title = "dl-alice"; assignedTo = $bobId }
Expect "create dl-alice" $dlA 201
$dlB = Call POST $delPath $bob @{ title = "dl-bob" }
Expect "create dl-bob" $dlB 201
$dlC = Call POST $delPath $alice @{ title = "dl-keep" }
Expect "create dl-keep" $dlC 201
$dlAPath = "/api/tasks/$($dlA.Json.id)"
$dlBPath = "/api/tasks/$($dlB.Json.id)"
$dlCPath = "/api/tasks/$($dlC.Json.id)"

# 47: only the task creator can delete. The project creator cannot delete someone else's task,
# and neither can the assignee (same rule as task update).
$f1 = Call DELETE $dlAPath $bob
Check "47  bob (member, assignee, not creator): 403" 403 $f1.Status
Check "47  403 has an ErrorResponse message" "True" ($null -ne $f1.Json.message)
Write-Host "case 47 message: $($f1.Json.message)"
$f2 = Call DELETE $dlBPath $alice
Check "47b alice (project creator, not task creator): 403" 403 $f2.Status
Check "47c same message for 47 and 47b" "True" ($f1.Json.message -eq $f2.Json.message)
Check "47d dl-alice still exists after the 403" 200 (Call GET $dlAPath $alice).Status
Check "47d dl-bob still exists after the 403" 200 (Call GET $dlBPath $bob).Status

# 48: 404 (not a member / other team / nonexistent), same message as task update; no token is 401
$n1 = Call DELETE $dlAPath $carol
Check "48  carol (not a member of D): 404" 404 $n1.Status
$n2 = Call DELETE $dlAPath $dave
Check "48b dave (other team): 404" 404 $n2.Status
$n3 = Call DELETE "/api/tasks/999999999" $alice
Check "48c nonexistent taskId: 404" 404 $n3.Status
Check "48d same message for 48, 48b and 48c" "True" (($n1.Json.message -eq $n3.Json.message) -and ($n2.Json.message -eq $n3.Json.message))
Check "48e same message as task update (case 34)" "True" ($n3.Json.message -eq (Call PATCH "/api/tasks/999999999" $alice @{ title = "x" }).Json.message)
Check "48f no token: 401" 401 (Call DELETE $dlAPath $null).Status
Check "48g taskId is not a number: 400" 400 (Call DELETE "/api/tasks/abc" $alice).Status
Check "48h after all the failures, dl-alice still exists" 200 (Call GET $dlAPath $alice).Status

# 49: the creator deletes: 204 with no body, and the task is gone
$r = Call DELETE $dlAPath $alice
Check "49  creator alice: 204" 204 $r.Status
Check "49  204 has no body" "" $r.Text
Check "49b GET detail by alice: 404" 404 (Call GET $dlAPath $alice).Status
Check "49b GET detail by bob (the former assignee): 404" 404 (Call GET $dlAPath $bob).Status
Check "49c list no longer has dl-alice (dl-bob, dl-keep remain)" "dl-keep,dl-bob" (Titles (Call GET $delPath $alice))
Check "49d other tasks are untouched (dl-keep GET: 200)" 200 (Call GET $dlCPath $alice).Status

# 50: deleting again is 404 (the task no longer exists), not 204
Check "50  delete the same task again: 404" 404 (Call DELETE $dlAPath $alice).Status

# 51: a deleted task cannot be updated or have its status changed
Check "51  PATCH on the deleted task: 404" 404 (Call PATCH $dlAPath $alice @{ title = "x" }).Status
Check "51b PATCH status on the deleted task: 404" 404 (Call PATCH "$dlAPath/status" $alice @{ status = "DONE" }).Status

# 52: bob deletes his own task (he is not the project creator). The project creator's task is not affected.
Check "52  bob (creator of dl-bob): 204" 204 (Call DELETE $dlBPath $bob).Status
Check "52  dl-bob is gone" 404 (Call GET $dlBPath $bob).Status
Check "52b list now has dl-keep only" "dl-keep" (Titles (Call GET $delPath $alice))

# 53: the project and its members are not affected by deleting tasks
Check "53  project D still exists" 200 (Call GET "/api/projects/$delProjectId" $alice).Status

# ---- project delete cases (DELETE /api/projects/{projectId} with tasks) ----
# Project X (alice = creator, bob = member) has tasks, one of them assigned to bob.
# Without deleting the tasks first, the foreign keys (tasks -> project_users / projects) make this a 500.
$xProject = Call POST "/api/teams/$teamId/projects" $alice @{ name = "X$suffix" }
Expect "create project for project delete cases" $xProject 201
$xProjectId = $xProject.Json.id
Expect "alice adds bob to project X" (Call POST "/api/projects/$xProjectId/members" $alice @{ userId = $bobId }) 201
$xPath = "/api/projects/$xProjectId/tasks"
$xA = Call POST $xPath $alice @{ title = "x-alice"; assignedTo = $bobId }
Expect "create x-alice" $xA 201
$xB = Call POST $xPath $bob @{ title = "x-bob" }
Expect "create x-bob" $xB 201
$xAPath = "/api/tasks/$($xA.Json.id)"
$xBPath = "/api/tasks/$($xB.Json.id)"

# 54: a failed delete (403 / 404) must not remove any task
Check "54  bob (member, not creator): 403" 403 (Call DELETE "/api/projects/$xProjectId" $bob).Status
Check "54b carol (not a member): 404" 404 (Call DELETE "/api/projects/$xProjectId" $carol).Status
Check "54c after the failures, x-alice still exists" 200 (Call GET $xAPath $alice).Status
Check "54c after the failures, x-bob still exists" 200 (Call GET $xBPath $alice).Status
Check "54c after the failures, project X still exists" 200 (Call GET "/api/projects/$xProjectId" $alice).Status

# 55: the creator deletes a project that has tasks (including an assigned one): 204, everything is gone
$r = Call DELETE "/api/projects/$xProjectId" $alice
Check "55  creator alice deletes project X with tasks: 204" 204 $r.Status
Check "55  204 has no body" "" $r.Text
Check "55b GET project X: 404" 404 (Call GET "/api/projects/$xProjectId" $alice).Status
Check "55b GET project X by bob (former member): 404" 404 (Call GET "/api/projects/$xProjectId" $bob).Status
Check "55c GET x-alice by alice: 404" 404 (Call GET $xAPath $alice).Status
Check "55c GET x-bob by bob: 404" 404 (Call GET $xBPath $bob).Status
Check "55d task list of project X: 404" 404 (Call GET $xPath $alice).Status
Check "55e delete project X again: 404" 404 (Call DELETE "/api/projects/$xProjectId" $alice).Status

# 56: deleting project X does not touch the tasks / project of another project (D)
Check "56  project D still exists" 200 (Call GET "/api/projects/$delProjectId" $alice).Status
Check "56b dl-keep in project D still exists" 200 (Call GET $dlCPath $alice).Status
Check "56c list of project D still has dl-keep" "dl-keep" (Titles (Call GET $delPath $alice))

# ---- member remove cases (DELETE /api/projects/{projectId}/members/{userId} with assigned tasks) ----
# Project Y (alice = creator, bob and carol = members). bob is the assignee of 2 tasks, carol of 1, 1 is unassigned.
# Project Z (alice = creator, bob = member). bob is the assignee of 1 task there.
# Without clearing assigned_to first, the foreign key (assigned_to, project_id -> project_users) makes this a 500.
$yProject = Call POST "/api/teams/$teamId/projects" $alice @{ name = "Y$suffix" }
Expect "create project Y" $yProject 201
$yProjectId = $yProject.Json.id
Expect "alice adds bob to Y" (Call POST "/api/projects/$yProjectId/members" $alice @{ userId = $bobId }) 201
Expect "alice adds carol to Y" (Call POST "/api/projects/$yProjectId/members" $alice @{ userId = $carolId }) 201
$zProject = Call POST "/api/teams/$teamId/projects" $alice @{ name = "Z$suffix" }
Expect "create project Z" $zProject 201
$zProjectId = $zProject.Json.id
Expect "alice adds bob to Z" (Call POST "/api/projects/$zProjectId/members" $alice @{ userId = $bobId }) 201

$yPath = "/api/projects/$yProjectId/tasks"
$yb1 = Call POST $yPath $alice @{ title = "y-bob1"; description = "keep"; assignedTo = $bobId }
Expect "create y-bob1" $yb1 201
$yb2 = Call POST $yPath $bob @{ title = "y-bob2"; assignedTo = $bobId }
Expect "create y-bob2 (created by bob)" $yb2 201
$yc = Call POST $yPath $alice @{ title = "y-carol"; assignedTo = $carolId }
Expect "create y-carol" $yc 201
$yn = Call POST $yPath $alice @{ title = "y-none" }
Expect "create y-none" $yn 201
$zb = Call POST "/api/projects/$zProjectId/tasks" $alice @{ title = "z-bob"; assignedTo = $bobId }
Expect "create z-bob" $zb 201
$yb1Path = "/api/tasks/$($yb1.Json.id)"
$yb2Path = "/api/tasks/$($yb2.Json.id)"
$ycPath = "/api/tasks/$($yc.Json.id)"
$ynPath = "/api/tasks/$($yn.Json.id)"
$zbPath = "/api/tasks/$($zb.Json.id)"

# state before the removal (the values are compared after it)
$yb1Before = (Call GET $yb1Path $alice).Json
$yb2Before = (Call GET $yb2Path $alice).Json
$ycBefore = (Call GET $ycPath $alice).Json
$ynBefore = (Call GET $ynPath $alice).Json
$zbBefore = (Call GET $zbPath $alice).Json
Check "57  before: y-bob1 is assigned to bob" $bobId $yb1Before.assignedTo
Check "57  before: y-bob2 is assigned to bob" $bobId $yb2Before.assignedTo

# 57: a failed removal (403 / 422 / 404) must not change any assignee
Check "57b bob (member, not creator) removes carol: 403" 403 (Call DELETE "/api/projects/$yProjectId/members/$carolId" $bob).Status
Check "57c alice removes herself (creator): 422" 422 (Call DELETE "/api/projects/$yProjectId/members/$aliceId" $alice).Status
Check "57d alice removes dave (not a member of Y): 404" 404 (Call DELETE "/api/projects/$yProjectId/members/$daveId" $alice).Status
Check "57e after the failures, y-bob1 is still assigned to bob" $bobId (Call GET $yb1Path $alice).Json.assignedTo
Check "57e after the failures, y-carol is still assigned to carol" $carolId (Call GET $ycPath $alice).Json.assignedTo
Check "57e after the failures, y-bob1 updatedAt is unchanged" "$($yb1Before.updatedAt)" "$((Call GET $yb1Path $alice).Json.updatedAt)"

# 58: the creator removes bob (who has assigned tasks): 204, and bob's tasks in Y get assignedTo = null
$r = Call DELETE "/api/projects/$yProjectId/members/$bobId" $alice
Check "58  alice removes bob (has assigned tasks): 204" 204 $r.Status
Check "58  204 has no body" "" $r.Text
$yb1After = (Call GET $yb1Path $alice).Json
$yb2After = (Call GET $yb2Path $alice).Json
Check "58b y-bob1: assignedTo is null" $null $yb1After.assignedTo
Check "58b y-bob2: assignedTo is null" $null $yb2After.assignedTo
Check "58c y-bob1: updatedAt is later than before" "True" ("$($yb1After.updatedAt)" -ne "$($yb1Before.updatedAt)")
Check "58c y-bob2: updatedAt is later than before" "True" ("$($yb2After.updatedAt)" -ne "$($yb2Before.updatedAt)")
Check "58d y-bob1: other fields are unchanged (title)" "y-bob1" $yb1After.title
Check "58d y-bob1: other fields are unchanged (description)" "keep" $yb1After.description
Check "58d y-bob1: other fields are unchanged (status)" "TODO" $yb1After.status
Check "58d y-bob1: other fields are unchanged (createdAt)" "$($yb1Before.createdAt)" "$($yb1After.createdAt)"
Check "58d y-bob2: still exists, createdBy is still bob" $bobId $yb2After.createdBy
Check "58e list of Y filtered by assignedTo=bob is empty" "" (Titles (Call GET "$yPath`?assignedTo=$bobId" $alice))
Check "58f bob is no longer a member of Y: 404 on Y tasks" 404 (Call GET $yb1Path $bob).Status

# 59: other people's / other projects' tasks are not touched
Check "59  y-carol: still assigned to carol" $carolId (Call GET $ycPath $alice).Json.assignedTo
Check "59  y-carol: updatedAt is unchanged" "$($ycBefore.updatedAt)" "$((Call GET $ycPath $alice).Json.updatedAt)"
Check "59b y-none: still unassigned" $null (Call GET $ynPath $alice).Json.assignedTo
Check "59b y-none: updatedAt is unchanged" "$($ynBefore.updatedAt)" "$((Call GET $ynPath $alice).Json.updatedAt)"
Check "59c z-bob (bob in another project Z): still assigned to bob" $bobId (Call GET $zbPath $alice).Json.assignedTo
Check "59c z-bob: updatedAt is unchanged" "$($zbBefore.updatedAt)" "$((Call GET $zbPath $alice).Json.updatedAt)"
Check "59d bob can still read z-bob (still a member of Z)" 200 (Call GET $zbPath $bob).Status
Check "59e removing bob again: 404" 404 (Call DELETE "/api/projects/$yProjectId/members/$bobId" $alice).Status

# ---- report ----
$results | Format-Table Case, Expected, Actual, Result -AutoSize
$ng = @($results | Where-Object { $_.Result -eq "NG" }).Count
Write-Host "NG: $ng / $($results.Count)"
if ($ng -gt 0) { exit 1 }
