# DB設計書

チーム向けタスク管理アプリのデータベース設計。

| 項目 | 内容 |
|---|---|
| DBMS | PostgreSQL |
| マイグレーション | Flyway（`src/main/resources/db/migration/V1__create_tables.sql`） |
| テーブル数 | 6 |
| 時刻の型 | `TIMESTAMPTZ`（Java側は `Instant`） |

## 1. ER図

```mermaid
erDiagram
    users ||--o{ teams : "created_by"
    users ||--o{ team_users : "所属"
    teams ||--o{ team_users : "メンバー"
    teams ||--o{ projects : "team_id"
    users ||--o{ projects : "created_by"
    projects ||--o{ project_users : "メンバー"
    team_users ||--o{ project_users : "(team_id, user_id)"
    projects ||--o{ tasks : "project_id"
    users ||--o{ tasks : "created_by"
    project_users |o--o{ tasks : "担当 (assigned_to, project_id)"

    users {
        BIGINT id PK
        VARCHAR(128) name
        VARCHAR(255) email UK
        VARCHAR(255) password_hash
        TIMESTAMPTZ created_at
        TIMESTAMPTZ updated_at
    }

    teams {
        BIGINT id PK
        BIGINT created_by FK
        VARCHAR(255) code_hash UK
        VARCHAR(128) name
        VARCHAR(255) description "NULL可"
        TIMESTAMPTZ created_at
        TIMESTAMPTZ updated_at
    }

    team_users {
        BIGINT team_id PK, FK
        BIGINT user_id PK, FK
        VARCHAR(20) role "OWNER / MEMBER"
        TIMESTAMPTZ created_at
        TIMESTAMPTZ updated_at
    }

    projects {
        BIGINT id PK
        BIGINT team_id FK
        BIGINT created_by FK
        VARCHAR(128) name
        VARCHAR(255) description "NULL可"
        TIMESTAMPTZ created_at
        TIMESTAMPTZ updated_at
    }

    project_users {
        BIGINT user_id PK, FK
        BIGINT project_id PK, FK
        BIGINT team_id FK
        TIMESTAMPTZ created_at
    }

    tasks {
        BIGINT id PK
        BIGINT project_id FK
        BIGINT assigned_to FK "NULL可"
        BIGINT created_by FK
        VARCHAR(128) title
        VARCHAR(255) description "NULL可"
        VARCHAR(20) status "TODO / IN_PROGRESS / DONE"
        DATE due_date "NULL可"
        TIMESTAMPTZ created_at
        TIMESTAMPTZ updated_at
    }
```

### 1.1 リレーションの読み方

| 関係 | カーディナリティ | 実現方法 |
|---|---|---|
| ユーザー ⇔ チーム（所属） | 多対多 | 中間テーブル `team_users`（`role` を持つ） |
| ユーザー ⇔ プロジェクト（参加） | 多対多 | 中間テーブル `project_users` |
| チーム → プロジェクト | 1対多 | `projects.team_id` |
| プロジェクト → タスク | 1対多 | `tasks.project_id` |
| ユーザー → チーム（作成者） | 1対多 | `teams.created_by` |
| ユーザー → プロジェクト（作成者） | 1対多 | `projects.created_by` |
| ユーザー → タスク（作成者） | 1対多 | `tasks.created_by` |
| プロジェクトメンバー → タスク（担当） | 1対多（タスク側は任意） | `tasks.assigned_to`（NULL可）。`project_id` と組にした複合FK |

`team_users` と `project_users` は、単なる「ユーザーとチーム（プロジェクト）の対応表」ではなく、
次の2つの意味を持つ。

- `team_users`：ユーザーがチームに属することと、そのロール（`OWNER` / `MEMBER`）。
- `project_users`：ユーザーがプロジェクトに参加していること。参加できるのは、同じチームのメンバーだけ。

## 2. テーブル定義

共通ルール：

- 主キーの `id` は `BIGINT GENERATED ALWAYS AS IDENTITY`（DBが採番。アプリからは値を指定できない）。
- `created_at` / `updated_at` は `TIMESTAMPTZ NOT NULL DEFAULT now()`。ただし `updated_at` はDBトリガーを使わず、Java側（Entity）で更新する。
- 文字列の長さ：名前・タイトルは128、メール・説明・ハッシュは255。

### 2.1 users（ユーザー）

| カラム | 型 | NULL | 既定値 | キー・制約 | 説明 |
|---|---|---|---|---|---|
| id | BIGINT | NOT NULL | IDENTITY | PK | ユーザーID |
| name | VARCHAR(128) | NOT NULL | | | 表示名 |
| email | VARCHAR(255) | NOT NULL | | UNIQUE | ログインに使うメールアドレス |
| password_hash | VARCHAR(255) | NOT NULL | | | ハッシュ化したパスワード（平文は保存しない） |
| created_at | TIMESTAMPTZ | NOT NULL | now() | | 作成日時 |
| updated_at | TIMESTAMPTZ | NOT NULL | now() | | 更新日時 |

### 2.2 teams（チーム）

| カラム | 型 | NULL | 既定値 | キー・制約 | 説明 |
|---|---|---|---|---|---|
| id | BIGINT | NOT NULL | IDENTITY | PK | チームID |
| created_by | BIGINT | NOT NULL | | FK → users(id) | 作成者 |
| code_hash | VARCHAR(255) | NOT NULL | | UNIQUE | 参加用チームコードのハッシュ |
| name | VARCHAR(128) | NOT NULL | | | チーム名 |
| description | VARCHAR(255) | NULL | | | 説明 |
| created_at | TIMESTAMPTZ | NOT NULL | now() | | 作成日時 |
| updated_at | TIMESTAMPTZ | NOT NULL | now() | | 更新日時 |

チームコードは平文で保存せず、ハッシュ（`code_hash`）だけを保存する。
`UNIQUE` により、同じコードのチームが2つできることをDBで防ぐ。

### 2.3 team_users（チームメンバー）

| カラム | 型 | NULL | 既定値 | キー・制約 | 説明 |
|---|---|---|---|---|---|
| team_id | BIGINT | NOT NULL | | PK, FK → teams(id) | チームID |
| user_id | BIGINT | NOT NULL | | PK, FK → users(id) | ユーザーID |
| role | VARCHAR(20) | NOT NULL | | CHECK (`OWNER`, `MEMBER`) | チーム内のロール |
| created_at | TIMESTAMPTZ | NOT NULL | now() | | 参加日時 |
| updated_at | TIMESTAMPTZ | NOT NULL | now() | | 更新日時（ロール変更など） |

主キーは `(team_id, user_id)` の複合主キー。同じユーザーが同じチームに2回参加することはできない。

### 2.4 projects（プロジェクト）

| カラム | 型 | NULL | 既定値 | キー・制約 | 説明 |
|---|---|---|---|---|---|
| id | BIGINT | NOT NULL | IDENTITY | PK | プロジェクトID |
| team_id | BIGINT | NOT NULL | | FK → teams(id) | 所属チーム |
| created_by | BIGINT | NOT NULL | | FK → users(id) | 作成者 |
| name | VARCHAR(128) | NOT NULL | | | プロジェクト名 |
| description | VARCHAR(255) | NULL | | | 説明 |
| created_at | TIMESTAMPTZ | NOT NULL | now() | | 作成日時 |
| updated_at | TIMESTAMPTZ | NOT NULL | now() | | 更新日時 |

`UNIQUE(id, team_id)` は、`id` だけで一意なので制約としては冗長に見えるが、
`project_users` の複合外部キー `(project_id, team_id)` の参照先にするために必要（4章を参照）。

### 2.5 project_users（プロジェクトメンバー）

| カラム | 型 | NULL | 既定値 | キー・制約 | 説明 |
|---|---|---|---|---|---|
| user_id | BIGINT | NOT NULL | | PK, FK（複合） | ユーザーID |
| project_id | BIGINT | NOT NULL | | PK, FK（複合） | プロジェクトID |
| team_id | BIGINT | NOT NULL | | FK（複合） | プロジェクトが属するチームのID |
| created_at | TIMESTAMPTZ | NOT NULL | now() | | 参加日時 |

- 主キーは `(user_id, project_id)`。
- 外部キーは2本の複合外部キー：
  - `(team_id, user_id)` → `team_users(team_id, user_id)`
  - `(project_id, team_id)` → `projects(id, team_id)`
- `updated_at` は持たない（メンバーは追加と削除だけで、更新する項目が無い）。

### 2.6 tasks（タスク）

| カラム | 型 | NULL | 既定値 | キー・制約 | 説明 |
|---|---|---|---|---|---|
| id | BIGINT | NOT NULL | IDENTITY | PK | タスクID |
| project_id | BIGINT | NOT NULL | | FK → projects(id) | 所属プロジェクト |
| assigned_to | BIGINT | NULL | | FK → users(id)、複合FK | 担当者（未設定はNULL） |
| created_by | BIGINT | NOT NULL | | FK → users(id) | 作成者 |
| title | VARCHAR(128) | NOT NULL | | | タイトル |
| description | VARCHAR(255) | NULL | | | 説明 |
| status | VARCHAR(20) | NOT NULL | | CHECK (`TODO`, `IN_PROGRESS`, `DONE`) | 状態 |
| due_date | DATE | NULL | | | 期限（日付のみ） |
| created_at | TIMESTAMPTZ | NOT NULL | now() | | 作成日時 |
| updated_at | TIMESTAMPTZ | NOT NULL | now() | | 更新日時 |

`status` の初期値はDBには持たせず、アプリ側（タスク作成時）で `TODO` を設定する。

## 3. 制約一覧

### 3.1 外部キー

| テーブル | カラム | 参照先 | 備考 |
|---|---|---|---|
| teams | created_by | users(id) | |
| team_users | team_id | teams(id) | |
| team_users | user_id | users(id) | |
| projects | team_id | teams(id) | |
| projects | created_by | users(id) | |
| project_users | (team_id, user_id) | team_users(team_id, user_id) | 複合FK |
| project_users | (project_id, team_id) | projects(id, team_id) | 複合FK |
| tasks | project_id | projects(id) | |
| tasks | created_by | users(id) | |
| tasks | assigned_to | users(id) | |
| tasks | (assigned_to, project_id) | project_users(user_id, project_id) | 複合FK |

どの外部キーにも `ON DELETE` を指定していない（既定の `NO ACTION`）。
参照されている行は削除できず、親を消す前に子を消す必要がある（5章を参照）。

### 3.2 UNIQUE制約

| テーブル | カラム | 目的 |
|---|---|---|
| users | email | メールアドレスの重複登録を防ぐ |
| teams | code_hash | チームコードの重複を防ぐ |
| projects | (id, team_id) | `project_users` の複合FKの参照先にする |

### 3.3 CHECK制約

| テーブル | カラム | 許可する値 |
|---|---|---|
| team_users | role | `OWNER`, `MEMBER` |
| tasks | status | `TODO`, `IN_PROGRESS`, `DONE` |

Java側では `TeamRole` / `TaskStatus`（enum）を `@Enumerated(EnumType.STRING)` で保存する。
DBの `CHECK` は、アプリを経由しない不正な値の書き込みに対する最後の防御になる。

## 4. 複合外部キーで守っている整合性

アプリ側のチェックだけでなく、DBの制約として整合性を保証している。

### 4.1 プロジェクトメンバーは、同じチームのメンバーに限る

`project_users` は2本の複合FKを持つ。

```
project_users(team_id, user_id)    → team_users(team_id, user_id)
project_users(project_id, team_id) → projects(id, team_id)
```

- 1本目：その `team_id` に所属する `user_id` でなければ登録できない。
- 2本目：その `project_id` が、その `team_id` のプロジェクトでなければ登録できない。

2本が同じ `team_id` を共有するので、
「ユーザーが属するチーム ＝ プロジェクトが属するチーム」がDBで保証される。
他のチームのユーザーを、アプリのバグでプロジェクトに入れてしまうことがない。

2本目の参照先 `projects(id, team_id)` には一意性が必要なので、`projects` に `UNIQUE(id, team_id)` を付けている。

### 4.2 タスクの担当者は、同じプロジェクトのメンバーに限る

```
tasks(assigned_to, project_id) → project_users(user_id, project_id)
```

PostgreSQLの複合外部キーは、既定の `MATCH SIMPLE` では、
**構成カラムのどれか1つでも `NULL` ならチェックされない。**
このため、担当者が未設定（`assigned_to IS NULL`）のタスクは、この制約に関係なく登録できる。
担当者を設定したときだけ、「そのプロジェクトのメンバーであること」が検査される。

### 4.3 DBでは守れないルール（Serviceで保証する）

次のルールはDBの制約では表現しにくいため、Serviceのトランザクションで保証する。

| ルール | 備考 |
|---|---|
| 最後のOWNERは退出・削除できない | 同時実行で、OWNERが0人になる恐れがある。排他制御が必要（方式は未定） |
| プロジェクト作成者は、そのプロジェクトのメンバーである | 作成時に `project_users` へ同時登録する |
| 作成したプロジェクトが残っているユーザーは、チームから外れられない | |
| 担当者は、タスク作成・更新のときにメンバーであることを確認する | DBの複合FKが最終防衛線 |

## 5. 削除時の順序

外部キーが `NO ACTION` なので、子から順に消す。

### 5.1 チーム削除

```
tasks → project_users → projects → team_users → teams
```

| 順 | 消す対象 | 先に消す理由 |
|---|---|---|
| 1 | tasks | `project_id` で projects を、`(assigned_to, project_id)` で project_users を参照している |
| 2 | project_users | `(team_id, user_id)` で team_users を、`(project_id, team_id)` で projects を参照している |
| 3 | projects | `team_id` で teams を参照している |
| 4 | team_users | `team_id` で teams を参照している |
| 5 | teams | |

### 5.2 プロジェクト削除

```
tasks → project_users → projects
```

### 5.3 プロジェクトメンバー削除

1. そのユーザーが担当のタスク（同じプロジェクト）の `assigned_to` を `NULL` にする（`updated_at` も更新）。
2. `project_users` から削除する。

1 を先にやらないと、`tasks` の複合FKが `project_users` の行を参照したままになり、2 が失敗する。
仕様として、担当タスク自体は削除せず残す。

## 6. インデックス

主キーとUNIQUE制約には、PostgreSQLが自動でインデックスを作る。
下表は、`V1__create_tables.sql` で明示的に作成しているもの。

| インデックス | テーブル | カラム | 用途 |
|---|---|---|---|
| idx_team_users_user_id | team_users | user_id | 自分が所属するチームの一覧 |
| idx_projects_team_id | projects | team_id | チーム内のプロジェクト一覧 |
| idx_project_users_project_id | project_users | project_id | プロジェクトのメンバー一覧 |
| idx_project_users_team_id_user_id | project_users | (team_id, user_id) | チームメンバー削除時の、そのユーザーのプロジェクト参加の検索 |
| idx_tasks_project_id | tasks | project_id | プロジェクト内のタスク一覧 |
| idx_tasks_assigned_to_project_id | tasks | (assigned_to, project_id) | 担当タスクの検索（メンバー削除時の担当解除） |

- `team_users` の主キー `(team_id, user_id)` は `team_id` が先頭なので、`user_id` だけでの検索には使えない。そのため `idx_team_users_user_id` が必要。
- 同じ理由で、`project_users` の主キー `(user_id, project_id)` は `project_id` だけの検索に使えないため、`idx_project_users_project_id` を作っている。

## 7. 設計方針

| 方針 | 内容 |
|---|---|
| 採番 | `GENERATED ALWAYS AS IDENTITY`。アプリがIDを指定できないようにする |
| 日時 | `TIMESTAMPTZ`。時点を保持する（入力時のタイムゾーン名やオフセットは保持しない） |
| `updated_at` | DBトリガーではなくJava側で更新する。`created_at` / `updated_at` にはDBの `DEFAULT now()` もある |
| 物理削除 | 論理削除（削除フラグ）は使わず、すべて物理削除する |
| 整合性 | 可能なものは外部キー・複合外部キー・CHECKでDBに持たせ、DBで表現できない業務ルールはServiceのトランザクションで守る |
| 重複防止 | UNIQUE制約を最終防衛線にする。Serviceでの事前チェックだけでは、同時リクエストの競合を防げない |
| Entityのリレーション | Entityは `@ManyToOne` などを使わず、外部キーを `Long` のフィールドで持つ。結合が必要な検索はRepositoryのクエリで書く |

## 8. テーブルとEntityの対応

| テーブル | Entity | 主キー | 継承 |
|---|---|---|---|
| users | `user.entity.User` | `id` | `BaseTimeEntity` |
| teams | `team.entity.Team` | `id` | `BaseTimeEntity` |
| team_users | `team.entity.TeamUser` | `TeamUserId`（`@EmbeddedId`） | `BaseTimeEntity` |
| projects | `project.entity.Project` | `id` | `BaseTimeEntity` |
| project_users | `project.entity.ProjectUser` | `ProjectUserId`（`@EmbeddedId`） | なし（`created_at` のみ） |
| tasks | `task.entity.Task` | `id` | `BaseTimeEntity` |

`BaseTimeEntity` は `created_at` / `updated_at` を持つ共通の親クラス。
