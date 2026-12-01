# チーム向けタスク管理アプリ

[![CI](https://github.com/ko-coding/task-manager/actions/workflows/ci.yml/badge.svg)](https://github.com/ko-coding/task-manager/actions/workflows/ci.yml)

複数人でタスクを共有・管理するための REST API です。チームごとにプロジェクトを作り、プロジェクトの中でタスクの担当・進捗・期限を管理できます。ブラウザから API を使える簡単な画面も付けています（画面は AI で作成。詳しくは「画面（フロントエンド）」）。

## デモ

https://task-manager-p01p.onrender.com/

- 次のデモ用アカウントで、すぐにログインできる（チームとプロジェクトのサンプルを入れてある）。
  - メールアドレス：`demo@example.com`
  - パスワード：`password123`
- 無料のホスティング（Render と Neon）で動かしている。しばらく使われていないと停止するので、**最初の表示に 1 分ほどかかることがある**。
- 誰でも使える公開の環境なので、個人情報は入力しない。データは予告なく消すことがある。

| チームの画面 | プロジェクトのタスク一覧 |
| --- | --- |
| ![チームの画面。メンバー一覧と、昇格・削除のボタン](docs/images/team.png) | ![プロジェクトのタスク一覧。ステータスの変更・編集・削除のボタン](docs/images/project.png) |

## 概要

### 主な機能

- **チーム**: チームを作成し、チームコードで参加できる。役割は OWNER と MEMBER の 2 つ。OWNER はチームの更新・削除、メンバーの昇格・削除ができる。
- **プロジェクト**: チームの中に作成できる。プロジェクトのメンバーだけが見られる（チームの OWNER でも、メンバーでなければ見られない）。
- **タスク**: 担当者・ステータス（TODO / IN_PROGRESS / DONE）・期限を設定できる。絞り込みとページングに対応。
- **認証・認可**: JWT でログインする。操作ごとに権限がある（例：タスクの更新は作成者だけ、ステータスの更新は作成者か担当者）。
- **画面**: ブラウザから、上の機能を一通り使える（AI で作成した簡単な画面）。

## 技術スタック

| 分類             | 技術                                 | 用途                                           |
| ---------------- | ------------------------------------ | ---------------------------------------------- |
| 言語             | Java 17                              |                                                |
| フレームワーク   | Spring Boot 4.1.2                    | アプリ全体の土台                               |
| Web              | Spring Web                           | REST API（28 本）の実装                        |
| 画面             | HTML / CSS / JavaScript（ES Modules） | ビルドなし。AI で作成。API と同じ URL で配信   |
| 認証・認可       | Spring Security、JWT（jjwt）、BCrypt | JWT によるログイン認証、パスワードのハッシュ化 |
| データアクセス   | Spring Data JPA（Hibernate）、JPQL   | DB の読み書き。検索・絞り込みは JPQL で記述    |
| 入力チェック     | Bean Validation                      | リクエストの値の検証                           |
| DB               | PostgreSQL 17                        | データの保存                                   |
| マイグレーション | Flyway                               | テーブル定義のバージョン管理                   |
| 開発環境         | Docker / Docker Compose              | PostgreSQL の起動                              |
| ビルド           | Maven                                |                                                |
| テスト           | JUnit 5、Mockito                     | Service 層中心の単体テスト（129 件）           |
| バージョン管理   | Git / GitHub                         |                                                |

## 構成

### 公開環境

```mermaid
flowchart LR
    B[ブラウザ] -->|HTTPS| A
    subgraph R[Render：Docker]
        A[Spring Boot<br/>画面の配信 + REST API]
    end
    A -->|JDBC| D[(Neon：PostgreSQL)]
```

- 画面（HTML / CSS / JavaScript）と API は、同じ Spring Boot のアプリから配信する。
- テーブルは、起動時に Flyway が作る。
- ローカルでは、`docker compose` でアプリと PostgreSQL を起動する。

### アプリの層

```mermaid
flowchart LR
    REQ[リクエスト] --> F[JwtAuthenticationFilter<br/>トークンの検証]
    F --> C[Controller<br/>入力チェック]
    C --> S[Service<br/>権限の確認・業務の処理]
    S --> RP[Repository<br/>Spring Data JPA / JPQL]
    RP --> DB[(PostgreSQL)]
```

- 権限の確認（メンバーか、OWNER か、作成者か）は Service で行う。
- エラーは `GlobalExceptionHandler` で、`{status, message}` の形にそろえている。

## 設計のポイント

### 存在を漏らさない権限設計

- **課題**: メンバーでない人に「権限がありません（403）」を返すと、そのチームやプロジェクトが存在することがわかってしまう。
- **対応**: メンバーでない人には、存在しない ID と同じ 404 と同じメッセージを返す。403 は「メンバーだが権限がない」場合だけ使う。
- **補足**: 実機確認のスクリプトで、2 つのメッセージが同じことを確認している。

### 最後の OWNER を守る（排他制御）

- **課題**: OWNER が 2 人いるとき、同時に退出すると、どちらも「他に OWNER が存在する」と判断して、OWNER が 0 人になる恐れがある。
- **対応**: チームの行を悲観ロックして、チームの退出・メンバー削除を 1 つずつ処理する。人数の確認はロックを取得後に行う。
- **補足**: 同時に実行した検証はまだ行っていない。単体テストはモックなのでロックの効果は確認できていない。

### チームコードはハッシュで保存する

- **課題**: チームコードを平文で保存してしまうと DB の中身が漏れた際、そのまま使用されてしまう。
- **対応**: チーム作成時に 1 回だけ平文のコードを返し、DB には SHA-256 のハッシュだけを保存する。参加するときは、入力されたコードをハッシュにして検索する。コードは `SecureRandom` で作る 12 文字（紛らわしい `0` / `O` / `1` / `I` を除いた 32 種類）。十分に長い乱数なので、速い SHA-256 でも総当たりは現実的でない。
- **補足**: 平文のコードは再確認できない（紛失時の再発行 API は未実装のため今後追加したい）。総当たりを防ぐための試行回数制限は未実装。

### 並び替えは許可リストで制限する

- **課題**: 一覧 API の `sort` パラメータの文字列を、そのままクエリに使用すると、想定外の項目（`email` など）で並べ替えられたり、クエリが壊れたりする。
- **対応**: 並び替えに使用できる項目を、API ごとに決めておく。許可していない項目は 400 を返す。
- **補足**: 最後に必ず `id` で並べ、ページをまたいでも並びが変わらないようにしている。`null` を含む項目は、必ず最後にしている。

### 画面は同じ URL から配信する（CORS を使わない）

- **課題**: 画面を別のサーバー（別のオリジン）に置くと、ブラウザの制限のため、API を呼ぶために CORS の設定が必要になり、ホスティングも増える。
- **対応**: 画面（ビルドなしの HTML / CSS / JavaScript）を Spring Boot の静的リソースとして、API と同じ URL から配信する。認証なしで開けるのは、画面のファイル（GET だけ）と、登録・ログインだけにしている。`/api/**` は認証が必要なまま。
- **補足**: トークンは `sessionStorage` に保存する（タブを閉じると消える）。XSS で盗まれる可能性は残るので、ユーザーが入力した文字は `textContent` だけで表示し、`innerHTML` は使っていない。

## 起動方法

### 前提

- Docker（Docker Compose）

### 手順

1. リポジトリを取得する。

   ```
   git clone https://github.com/ko-coding/task-manager.git
   cd task-manager
   ```

2. `.env.example` をコピーして `.env` を作る。

   ```
   cp .env.example .env
   ```

   `.env` の `JWT_SECRET` を、32 バイト以上の乱数を Base64 にした値に書き換える（`.env.example` の値のままでは起動しない）。

   ```
   # PowerShell
   $b = New-Object byte[] 48; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); [Convert]::ToBase64String($b)

   # macOS / Linux
   openssl rand -base64 48
   ```

3. 起動する。PostgreSQL とアプリが起動し、テーブルは Flyway が自動で作る。

   ```
   docker compose up --build
   ```

### 動作確認

`http://localhost:8080` で起動する。ブラウザで開くと、画面から操作できる（「画面（フロントエンド）」を参照）。API を直接呼ぶ場合は、ユーザーを登録して、ログインしてみる。

**PowerShell**

```powershell
$signup = @{ name = "alice"; email = "alice@example.com"; password = "password123" } | ConvertTo-Json
Invoke-RestMethod -Method Post -Uri http://localhost:8080/api/auth/signup -ContentType "application/json" -Body $signup

$login = @{ email = "alice@example.com"; password = "password123" } | ConvertTo-Json
$res = Invoke-RestMethod -Method Post -Uri http://localhost:8080/api/auth/login -ContentType "application/json" -Body $login

# ログインで返ったトークンを付けて、自分の情報を取得する
Invoke-RestMethod -Uri http://localhost:8080/api/users/me -Headers @{ Authorization = "Bearer $($res.accessToken)" }
```

**macOS / Linux（curl）**

```bash
curl -X POST http://localhost:8080/api/auth/signup -H "Content-Type: application/json" -d '{"name":"alice","email":"alice@example.com","password":"password123"}'
curl -X POST http://localhost:8080/api/auth/login -H "Content-Type: application/json" -d '{"email":"alice@example.com","password":"password123"}'
```

ログインで返る `accessToken` を、`Authorization: Bearer <accessToken>` のヘッダーに付けると、ほかの API を呼べる。

### 停止

```
docker compose down      # コンテナを止める（データは残る）
docker compose down -v   # データも削除する
```

## 画面（フロントエンド）

ブラウザから API を使えるように、簡単な画面を付けている。**フロントエンドは AI（Claude）で作成した。** このリポジトリの中心はバックエンドで、画面は「API を使えること」を見せるためのもの。API を呼ぶ流れ（トークンの保存、401 のときの処理、通信の共通部分）は、自分で説明できるようにしている。

- **技術**: ビルドなしの HTML / CSS / JavaScript（ES Modules）。Node.js、フレームワーク、外部ライブラリは使っていない。ファイルは `src/main/resources/static/` にある。
- **配信**: Spring Boot の静的リソースとして、API と同じ URL から配信する。

### できること

- **ログイン・ユーザー登録**: 登録すると、そのままログインされる。
- **チーム**: 一覧、作成、チームコードで参加。作成した直後のチームコードは、1 回だけ表示される（再表示はできない）。チームの画面では、メンバー一覧、チームの編集・削除（OWNER）、メンバーの OWNER への昇格・削除（OWNER）、退出ができる。
- **プロジェクト**: 一覧、作成。プロジェクトの画面では、プロジェクトの編集・削除、メンバーの追加・削除ができる（作成者）。
- **タスク**: 一覧（ステータス・キーワード・担当者・期限の範囲での絞り込み、並び替え、ページング）、作成、編集（作成者）、ステータスの更新（作成者か担当者）、削除（作成者）。
- 権限のない操作のボタンは出さない。ただし、最終的な判断はサーバーが行う。サーバーが拒否したとき（403・404・422）のメッセージも、画面に出す。

### 使い方

1. 「起動方法」のとおりに起動して、`http://localhost:8080` を開く。
2. 「アカウントを作成する」で登録する。
3. 「チーム」でチームを作る。表示されるチームコードは、この 1 回しか表示されない。
4. 別のアカウントで登録して、チームコードを入力して参加する。
5. 「プロジェクト」でプロジェクトを作り、プロジェクトの中でタスクを作る。別のメンバーをプロジェクトに入れるには、プロジェクトの画面の「プロジェクトの管理」から追加する。

### 画面の仕組み

- **画面の切り替え**: URL の `#` 以降（`#/teams`、`#/projects/1` など）で切り替える。
- **通信の共通部分（`js/api.js`）**: トークンを付ける。通信が 3 秒以上かかったら「サーバーを起動しています」と表示する（無料のホスティングでは、止まったあとの起動に時間がかかることがあるため）。応答の本文が JSON でなくても壊れない。401 を受けたら、トークンを捨ててログイン画面に戻す。
- **スマホの幅**でも使える（簡単なレスポンシブ）。

### 制限

- チームコードの再表示・再発行はできない（API が未実装）。
- タスクの担当者・作成者の名前は、プロジェクトのメンバー一覧（最大 100 人）から引く。100 人を超えるプロジェクトでは、名前の代わりにユーザー ID を表示する。
- 画面の自動テストは書いていない。

## API一覧

認証が必要な API は、`Authorization: Bearer <accessToken>` のヘッダーを付けて呼ぶ。

### 認証・ユーザー

| メソッド | パス             | 概要                     | 権限         |
| -------- | ---------------- | ------------------------ | ------------ |
| POST     | /api/auth/signup | ユーザー登録             | 誰でも       |
| POST     | /api/auth/login  | ログイン（JWT を発行）   | 誰でも       |
| GET      | /api/users/me    | ログイン中のユーザー情報 | ログイン済み |

### チーム

| メソッド | パス                                      | 概要                                           | 権限             |
| -------- | ----------------------------------------- | ---------------------------------------------- | ---------------- |
| POST     | /api/teams                                | チーム作成（作成者は OWNER）                   | ログイン済み     |
| GET      | /api/teams                                | 自分のチーム一覧（検索・ページング・並び替え） | ログイン済み     |
| GET      | /api/teams/{teamId}                       | チーム詳細                                     | チームのメンバー |
| POST     | /api/teams/join                           | チームコードで参加                             | ログイン済み     |
| PATCH    | /api/teams/{teamId}                       | チーム更新                                     | OWNER            |
| DELETE   | /api/teams/{teamId}                       | チーム削除（配下のデータも削除）               | OWNER            |
| GET      | /api/teams/{teamId}/members               | メンバー一覧                                   | チームのメンバー |
| GET      | /api/teams/{teamId}/members/{userId}      | メンバー詳細                                   | チームのメンバー |
| PATCH    | /api/teams/{teamId}/members/{userId}/role | ロール変更（MEMBER → OWNER のみ）              | OWNER            |
| DELETE   | /api/teams/{teamId}/members/me            | チームから退出                                 | チームのメンバー |
| DELETE   | /api/teams/{teamId}/members/{userId}      | メンバー削除                                   | OWNER            |

### プロジェクト

| メソッド | パス                                       | 概要                           | 権限                   |
| -------- | ------------------------------------------ | ------------------------------ | ---------------------- |
| POST     | /api/teams/{teamId}/projects               | プロジェクト作成               | チームのメンバー       |
| GET      | /api/projects                              | 自分が参加するプロジェクト一覧 | ログイン済み           |
| GET      | /api/projects/{projectId}                  | プロジェクト詳細               | プロジェクトのメンバー |
| PATCH    | /api/projects/{projectId}                  | プロジェクト更新               | プロジェクトの作成者   |
| DELETE   | /api/projects/{projectId}                  | プロジェクト削除               | プロジェクトの作成者   |
| GET      | /api/projects/{projectId}/members          | メンバー一覧                   | プロジェクトのメンバー |
| POST     | /api/projects/{projectId}/members          | メンバー追加                   | プロジェクトの作成者   |
| DELETE   | /api/projects/{projectId}/members/{userId} | メンバー削除                   | プロジェクトの作成者   |

### タスク

| メソッド | パス                            | 概要                                         | 権限                       |
| -------- | ------------------------------- | -------------------------------------------- | -------------------------- |
| POST     | /api/projects/{projectId}/tasks | タスク作成                                   | プロジェクトのメンバー     |
| GET      | /api/projects/{projectId}/tasks | タスク一覧（絞り込み・ページング・並び替え） | プロジェクトのメンバー     |
| GET      | /api/tasks/{taskId}             | タスク詳細                                   | プロジェクトのメンバー     |
| PATCH    | /api/tasks/{taskId}             | タスク更新                                   | タスクの作成者             |
| PATCH    | /api/tasks/{taskId}/status      | ステータス更新                               | タスクの作成者または担当者 |
| DELETE   | /api/tasks/{taskId}             | タスク削除                                   | タスクの作成者             |

## テスト

### 単体テスト

JUnit 5 と Mockito で 129 件。`main` への push とプルリクエストのたびに、GitHub Actions で自動で実行している（PostgreSQL 17 のサービスコンテナを使う。設定は `.github/workflows/ci.yml`）。

```
./mvnw test
```

- Java 17 が必要。
- 起動方法の手順 2 で作った `.env` が必要。
- 1 件（`contextLoads`）だけ DB に接続する。`docker compose up -d db` で DB を起動しておく。起動していないと、その 1 件だけが失敗する。

### テストの方針と、まだないテスト

- Service 層を中心に、権限の確認、エラーの条件、処理の順番をテストしている。Repository はモックにしている。
- Controller のテスト（`@WebMvcTest`）と、DB に接続するテスト（`@DataJpaTest`）は未作成。代わりに、実機で確認するスクリプトを書いた。
- 実機で見つかった不具合の例：PostgreSQL の型推論エラー、`updatedAt` が古い値になる。モックの単体テストでは見つからなかった。
- 画面（フロントエンド）の自動テストは書いていない。代わりに、ブラウザ（Chrome）を自動で操作して、画面の動きを確認した（そのスクリプトは、リポジトリに入れていない）。

### 実機確認スクリプト

`scripts/` に PowerShell のスクリプトが 5 本ある（プロジェクト、プロジェクトメンバー、タスク、チーム、チームメンバー）。合計で約 450 件の確認をする。

アプリを起動してから、次のように実行する。

```powershell
powershell -ExecutionPolicy Bypass -File scripts\smoke-tasks.ps1
```

- 結果が `Case / Expected / Actual / Result` の表で出て、最後に `NG:` の件数が出る（`NG: 0` なら全部通っている）。
- 実行のたびに、DB にユーザーなどが増える（名前にタイムスタンプを入れているので、何度でも実行できる）。

## 今後の予定

現時点では、最初に決めた API 28 本と画面までを実装した。次のものを、今後追加していきたい。

### 機能

- チームコードの再発行（今は、作成直後に 1 回だけ表示される）
- チームの OWNER の降格、プロジェクトのメンバーが自分から抜ける機能
- 作成者がプロジェクトから外れたタスクを、プロジェクトの作成者が更新・削除できるようにする
- タスクのステータスの変更履歴や、通知

### セキュリティ

- ログインとチームコードの参加の試行回数制限（今は、総当たりを防ぐ仕組みがない）
- ログアウトや、発行したトークンの無効化（今は、有効期限の 60 分まで使える）
- 同時に実行したときの `500` を、`409` や `422` に変換する

### テスト・品質

- Controller のテスト（`@WebMvcTest`）と、実際の DB を使う Repository のテスト（Testcontainers など）
- 悲観ロック（最後の OWNER を守る処理）を、同時に実行して確かめる
- 型の合わない ID やパラメータの `400` を、ほかのエラーと同じ形にする

### ドキュメント

- Swagger UI（今の API 仕様書は、手で書いたもの）

## ドキュメント

- [API仕様書](docs/api.md): 共通の決まり（認証、エラー、ページング、PATCH の送り方）、28 本の API のリクエスト・レスポンス・エラー
- [DB設計書](docs/db-design.md): ER図、テーブル定義、制約一覧
