# ポケカ大会マネージャー Ver.3.1 — Neon＋Cloudflare版

Ver.3.0の大会仕様を維持し、Supabase依存を撤廃したオンライン版です。Cloudflare Workers（静的ファイル配信とAPI）とNeon PostgreSQL（永続データ・認証・トランザクション）で完結します。Cloudflare Pagesを別途作成する必要はありません。

**重要：この配布物は構築用ソースです。公開済みのWebアプリではありません。** HTMLを直接開くのではなく、以下の手順で環境を構築します。ローカルでのJS・模擬APIテストは合格していますが、Neon実DB、Wranglerビルド、実際の公開URL、無料枠CPU・通信性能は未検証です。大会前に必ず実環境テストを通してください。

## 0. 準備するもの

- PC（Windows/macOS/Linux）、Node.js 22以上（サポート中のLTS推奨）、ターミナル（WindowsならPowerShell）、テキストエディタ。
- Neonアカウント：https://console.neon.tech/ （Freeプラン）
- Cloudflareアカウント：https://dash.cloudflare.com/ （Workers Freeプラン）
- ZIPを解凍。`package.json` と `wrangler.jsonc` があるフォルダをターミナルで開く。独自ドメイン、X API、Supabase、Firebase、クレジットカードを用いた有料プランへの切替は前提にしない。

### 構成

```
参加者・主催者ブラウザ（HTTPS、同じURL）
       │
Cloudflare Workers Static Assets（site/ のみ配信）
       │ /api/pokeca_login, /api/pokeca_api
Cloudflare Worker（src/、入力検証・エラー処理）
       │ Neon serverless driver / HTTPS / DATABASE_URL secret
Neon PostgreSQL（非公開スキーマ・認証・権限制御・行ロック）
```

`site/` にはDB接続情報が一切不要です。パスワードハッシュ処理はDB、マッチング計算は主催者のブラウザで実行し、WorkerのCPU負荷を抑えます。参加者はCloudflareやNeonにアカウントを作成する必要がありません。

## 1. NeonのDBを構築する

1. Neon Consoleにサインインして専用の**新規**プロジェクトを作成。Freeを選択し、利用可能なら日本に近いリージョンを選択。PostgreSQLのサポート中のバージョン（例：17）、DB名は既定の `neondb` で構いません。既存業務DBを使用しないこと。画面名称はサービス更新で異なる場合があります。
2. SQL Editorを開き、対象ブランチ（例：main）、DB名、所有者ロール（例：neondb_owner）を確認する。`db/setup.sql` 全体を貼り付けて実行する。**初回のみ**。同じDBに繰り返し実行しない。エラーの場合は公開せず、ROLLBACKを実行し、エラーを確認する。
3. SQL Editorの別クエリで次を実行。管理ID・パスワードは自分で変更。12文字以上、72バイト以内。引用符を含まない十分長いランダムなものを推奨する。

```sql
select pokeca_private.set_admin('admin', 'REPLACE_WITH_A_STRONG_ADMIN_PASSWORD');
```

4. Worker専用のDBログインパスワードを生成する。管理者用アプリパスワードとは別物。PCで下記を実行すると、48文字のランダムな16進数を生成できる。

```bash
node -e "console.log(require('node:crypto').randomBytes(24).toString('hex'))"
```

5. SQL Editorで次を実行。`REPLACE_WITH_RANDOM_HEX` は生成した48文字に差し替える。setup.sqlが作成した `pokeca_runtime` を使う。**Neon ConsoleのCreate Roleボタンで別のロールを作成しない**（管理権限が付与されることがある）。

```sql
alter role pokeca_runtime login password 'REPLACE_WITH_RANDOM_HEX';
```

SQL Editorで入力したパスワードがクエリ履歴に残る可能性がある。より厳密に管理するなら、所有者接続でpsqlの `\password pokeca_runtime` を使うか、Neonが提供するパスワード再発行手段で初期値をローテーションする。所有者・DB接続文字列・管理者パスワードは誰にも共有しない。SQL Editorの履歴にも注意する。

6. 大会開催前に `db/smoke_test.sql` を所有者ロールで実行する。新規DBかテストDBでのみ実行。成功時はPASSのNOTICE（画面によって非表示）、エラーなし。最後はROLLBACKするためテスト大会・テストアカウントは残らない（連番には欠番が生じ得る）。エラー時はROLLBACKし原因を調査する。
7. Neon ConsoleのConnectで接続文字列を取得する。ブランチ・DB・ロール `pokeca_runtime` を選ぶ。選べない場合は所有者用接続文字列をローカルでコピーし、ユーザー名を `pokeca_runtime`、パスワードを手順4で設定した16進文字列に差し替える。ホスト・DB名・SSL設定は維持する。直接接続またはプール接続が利用可能。

```text
postgresql://pokeca_runtime:YOUR_RUNTIME_PASSWORD@YOUR_NEON_HOST/neondb?sslmode=require
```

これは形式例。実際のホスト名、DB名、接続オプションを使用する。`DATABASE_URL` は**Worker専用の秘密情報**。所有者ロールのURLをWorkerに登録しない。`site/` に書かない。Neon Data API、Neon Authは設定不要。

## 2. ローカルで起動する

ZIP展開後、`package.json` があるフォルダで実行する。

```bash
node -v
npm install
npm run check
npm test
```

初回はnpmへインターネット接続が必要。配布時の環境ではnpmレジストリへの接続ができなかったため、依存パッケージやpackage-lock.jsonは同梱していない。インストール時に生成されるlockファイルは以降の再現性のため保持する。以降の再インストールは `npm ci` を推奨。

`.dev.vars` というファイルを `wrangler.jsonc` と同じ場所に作り、以下を記載する（Windowsで `.dev.vars.txt` にならないよう注意）。

```dotenv
DATABASE_URL="postgresql://pokeca_runtime:YOUR_RUNTIME_PASSWORD@YOUR_NEON_HOST/neondb?sslmode=require"
```

```bash
npm run dev
```

ターミナルに表示される `http://localhost:8787` 等をPCのブラウザで開く。主催者を選択して手順1-3で設定したID/PWでログイン。ローカルWorkerから実Neonに接続するため、テスト用DBで実施するのが安全。`Ctrl+C` で停止。`.dev.vars` は公開・共有しない。

## 3. Cloudflare Workersへ公開する

1. CloudflareダッシュボードでWorkers Freeを確認。Workers & Pagesから初回に `workers.dev` のサブドメイン設定が求められる場合は設定する。
2. 必要なら `wrangler.jsonc` の `name` を他の既存Workerと重複しない名前（英小文字・数字・ハイフン）へ変更する。既定は `pokeca-tournament-neon`。
3. ターミナルでログインし、認可画面を完了する。

```bash
npx wrangler login
npx wrangler whoami
```

4. 初回は下記で公開する。Cloudflareが新規Workerを作成する。公開直後、秘密情報未設定のためAPIは503になるが、DBにアクセスできないのでデータは公開されない。必要なら `wrangler deploy --dry-run` を先に実行してビルド確認する。

```bash
npm run deploy
npx wrangler secret put DATABASE_URL
```

入力プロンプトに手順1-7で取得した**runtimeロールの接続文字列**を貼り付ける。ダッシュボードでもWorkers & Pages → 対象Worker → Settings → Variables and Secrets から Secret（平文変数ではない）として登録できる。秘密情報の設定後、必要に応じて `npm run deploy` を再実行する。表示されるURL（通常 `https://<worker-name>.<subdomain>.workers.dev`）を記録する。URLそのものは参加者に配布可能。

5. HTTPSの公開URLで主催者ログインを確認。スマホ別端末からも同じURLを開いて動作確認。`.dev.vars` やDB SQLを静的ファイルとして公開する必要はない。`site/` だけが静的配信対象。Workers Freeでは課金枠拡張を行わず、使用量超過時は利用停止を選ぶ。

## 4. 実環境の受入テスト（必ず実施）

### A. DBテスト
- 手順1-6のSQLを実行し、認証・権限・結果登録・デッキ非公開・アーカイブを確認する。
- `pokeca_runtime` は直接テーブル参照や管理者作成関数実行ができないことを確認する。SQLテストは権限カタログを検査する。可能なら専用ロールで別途接続し、`select * from pokeca_private.accounts;` が権限エラーになることを確認する。

### B. 実APIテスト（**テスト専用DB/Workerのみ**）
`tests/live_test.mjs` は実際のHTTP APIに対し、認証、PW再発行、デッキ非公開、主催者権限、共通タイマー、同一卓同時登録（片方のみ成功）、別卓同時登録（両方成功）、次回戦制限、大会終了・アーカイブ・ログアウトを検査する。4名・2回戦のテスト大会を作成し、成功時もアーカイブと4名のテストアカウントがDBに残る。進行中大会がある場合は中断するが、**本番環境では実行しない**。中断時のテストデータは専用DBごと破棄して構わない。専用のテスト用Neonプロジェクト・Workerを用意するか、本番導入前の隔離された検証環境で行う。

`.env.test` ファイルに設定（実際の値に変更）。

```dotenv
TEST_URL=https://YOUR-TEST-WORKER.workers.dev
TEST_ADMIN_ID=admin
TEST_ADMIN_PASSWORD=YOUR_TEST_ADMIN_PASSWORD
ALLOW_TEST_DATA=yes
```

```bash
node --env-file=.env.test tests/live_test.mjs
```

成功なら `PASS: live auth, ...`。失敗なら公開運用に進まない。`.env.test` は共有しない。

### C. 実機での大会通し確認
- 主催者PC/スマホと参加者のスマホ2～4台で別の認証を使用。参加者準備・デッキ登録、別端末から他人のデッキが取れないこと、同時結果入力、時間切れ、結果修正、次回戦、終了、CSV/JSONダウンロード、過去大会の再参照を確認。
- 5分以上操作しない状態（全タブを閉じる）にして再アクセス。Neonの自動復帰後にデータが維持されることを確認。
- 最大20名・30回戦の想定データでもAPI応答、Workers CPU時間・エラー率、Neon compute/egressを確認。無償枠のCPU制限超過がないことを確認して運用開始する。

## 5. 大会当日の操作

1. 主催者：大会名・人数（2～20）・回戦数（1～30）・対戦時間（1～180分）を入力。プレイヤーネーム・Twitter IDを登録し確定する。
2. 16桁のランダムなパスワードが各参加者に発行される。表示中にCSV出力または本人へ個別に配布する。DBにはbcryptハッシュのみ保存。再表示できないので紛失時は再発行する。CSVは他人へ共有しない。
3. 参加者：共通URLでTwitter ID（@有無・大小文字不問）・個別パスワードでログインし、デッキ名を登録。主催者はログイン済み・準備完了を確認できる。ログイン済みはその大会の画面に一度アクセスしたことを意味し、現在オンライン中かどうかではない。
4. 主催者：大会開始で初戦ランダム。必要に応じて未準備者の代理デッキ登録または警告付き強制開始が可能。主催者が共通タイマーを開始。
5. 勝者（引き分けは一方）が結果を登録。勝敗と双方の取得サイド0～6枚を入力。勝敗とサイドは独立。不戦勝は自動。最初の登録で確定し、対戦相手の承認不要。両者同時登録は先着1件のみ。誤登録は主催者訂正。
6. 全卓確定後、主催者が次回戦を生成。2回戦以降はスイスドロー。途中棄権・復帰は次回戦に反映。現在回戦は手動で確定。
7. 規定回戦終了後に大会終了・結果公開。全員が順位を確認可能。参加者は本人の戦績と実際に対戦した相手のデッキだけを確認可能。
8. 主催者：順位CSV・全対戦CSV・大会結果JSONを保存してから「大会を保存して初期化」。DBには大会が残り、選択欄から過去大会を確認可能。JSONは結果データのエクスポートであり、アプリへの再取込機能はない。参加者は自分の戦績CSVを保存可能。
9. 次の大会で同じTwitter IDの参加者を登録すると、旧PW・旧セッションは無効化、新PWで過去大会の戦績も確認できる。同一ID＝同一人物の身内運用が前提。

## 6. 設計・確定仕様

| 要件 | 実装 |
|---|---|
| 引き分け | 1点（勝3、負0） |
| 大会中の順位 | 全員閲覧可 |
| 大会中のデッキ | 主催者と本人のみ。DBのレスポンスから他人分を除外 |
| 対戦結果承認 | 即確定、先着1件、主催者訂正 |
| 大会後のデッキ | 本人および対戦相手のみ取得可能。主催者は全員分 |
| リセット | 保存済み大会として保持、新規作成に戻る |
| 時間切れ | 自動判定なし、手動登録 |
| サイド | 順位・マッチングに不使用 |

- 勝率＝実対戦勝数／実対戦数（引き分けは分母のみ）。不戦勝3点、実対戦数・OMW対象外。OMWは対戦相手勝率の平均、最低25%補正。OOMWは相手OMWの平均。順位＝勝ち点→OMW→OOMW→同点2名の場合のみ直接対決→事前抽選seed。
- マッチング：初戦完全ランダム。以降はビットマスクDPで再戦卓数、勝ち点差合計、異なる勝ち点の卓数、OMW差、OOMW差、乱数の順で最小化。奇数は不戦勝回数が少ない下位者を優先。再戦完全回避は保証しない。交流会向け独自仕様。
- 主催者ブラウザが組み合わせを計算、DBは主催者権限・重複・参加者過不足・回戦上限・未登録結果・revisionを検証。最適性そのものはDBで再計算しない（身内用途）。
- PostgreSQL `pokeca_private` に accounts（認証）、sessions（期限付きセッション）、attempts（失敗制限）、events（大会JSONB・revision・アーカイブ）の4テーブル。RLS有効、直接アクセス拒否、所有者のSECURITY DEFINER関数2本のみruntimeに許可。固定search_path、SQLパラメータ化。DB行ロックで結果重複・競合を制御。
- Worker APIはPOST、同一オリジン、JSONのみ、最大32KiB、操作名固定。APIレスポンスはno-store。静的画面のCSPは同一オリジン通信のみ。認証：bcrypt、32バイトのランダムセッショントークン（DBはSHA-256ハッシュ）、24時間期限、失敗8回/5分の制限（アカウント単位・未知ID共通）。タブのsessionStorageに保持。再発行時は既存セッション無効。ネットワーク失敗時に変更操作は自動再送しない。
- 10秒ポーリング（通常list/getの2リクエスト）。操作直後・手動更新・タブ復帰時に取得。バックグラウンド、終了・保存済み大会表示中、主催者の大会新規作成画面では定期同期停止。別の大会を閲覧中の新規大会確認は手動更新。タイマーはサーバーの期限と時刻差に基づく表示で、毎秒DBを書き換えない。
- 1つの進行中大会。参加者確定後の名前・ID・人数変更は未対応（開始前の登録取消→再登録）。大会開始後の本人デッキ変更不可。主催者の過去回戦訂正時も後続対戦表は変更しない。終了後は変更不可。
- Ver.3.0と同じくパスワード発行時のみ一覧表示。ログインコードはX本人性を保証しない。身内用途限定。完全な操作監査ログ、X OAuth、複数同時大会、V2/V3既存データ移行ツール、バックアップJSONの復元、自動延命処理は対象外。既存Supabaseの実データが存在する場合、別途移行が必要。

## 7. 無料枠と費用管理（2026-12-26参照）

| サービス | 無料枠の目安 |
|---|---|
| Neon Free | 100 CU時間/月/プロジェクト、1GBストレージ/プロジェクト、5GB公開通信/月/プロジェクト |
| Cloudflare Workers Free | 100,000リクエスト/日（UTC日付）、CPU 10ms/リクエスト、静的ファイル配信は無料 |

Neon Freeは5分無アクセスでコンピュートが休止し、次回アクセスで自動復帰。手動再開のための定期アクセスは不要。ただし月間compute・転送枠などの上限に達した場合は利用できなくなる可能性がある。Cloudflareも無料枠上限を超えるとエラーになる。無期限のサービス継続は保証されない。両サービスで有料プランへ変更しなければ、原則として無料枠の範囲で運用する。最新プランの条件を必ず確認する。

- 12名＋主催者、3時間、10秒間隔、2リクエスト/周期：13×3×3600÷10×2＝28,080件/日（操作分別、常時表示と仮定）。20名＋主催者、3時間で45,360件。20名・6時間なら90,720件で余裕が少ない。他Workerの利用と操作分も加算される。
- Neon computeを0.25 CUで3時間と仮定すると0.75 CU時間（実際は負荷で変動し、休止までの時間も加わる）。月に数回なら100 CU時間に収まる可能性が高いが、実測ではない。e.g. API get平均10KB、list平均2KBなら12名3時間の取得通信は約168MB（プロトコル等別、実際のJSONサイズで変動）。
- 大会中のみブラウザを開く。終了後はアーカイブしてタブを閉じる。定期keep-aliveジョブを作成しない。Neon ConsoleのUsage、Cloudflare WorkersのMetricsで確認する。月額0円は設計目標であって、稼働保証や費用保証ではない。

## 8. トラブルシューティング

| 症状 | 確認ポイント |
|---|---|
| npm install失敗 | インターネット接続、Nodeのバージョン、npm registryへの接続 |
| 503／DB接続できない | DATABASE_URLがSecretに設定済みか、runtimeのPW、Neon compute/転送上限、DB構築完了、正しいDB名・ブランチ。初回は自動復帰を待って手動で再取得。更新操作は結果確認後に再実行 |
| ID/PWエラー | 管理者/参加者の選択、配布PWの確認、再発行、5分の試行制限 |
| 409／更新競合 | 最新情報を取得し、結果がすでに登録済みか確認。主催者は再度操作 |
| Cloudflare 1102 | Worker CPU制限。Metricsで調査、データ量・負荷・設計を確認。無条件に有料化しない |
| 429 | ログイン試行制限またはWorkersリクエスト上限。どちらか確認 |
| 画面が直接開けない | HTML単体では動作しない。wrangler devまたは公開URLを使用 |
| アーカイブ後に次の大会が見えない | 「最新情報を取得」から大会選択を更新。新規発行されたPWで再ログイン |

本番の認証情報・DB接続文字列・参加者PWをチャットやスクリーンショットで共有しない。大会前にV2のオフライン版も予備として確保し、CSV/JSONを主催者が保管する。

## 9. 同梱ファイルと検証結果

- `site/`: 画面、スタイル、既存マッチングエンジン、CSP等。
- `src/worker.mjs`: Neon HTTPドライバーによるDB接続。
- `src/api.mjs`: WorkerのAPIゲートウェイ。
- `db/setup.sql`, `db/smoke_test.sql`: Neon DB構築・SQL受入テスト。
- `wrangler.jsonc`, `package.json`, `.gitignore`: デプロイ設定・依存定義・秘密情報除外設定。
- `tests/engine.test.js`: 190大会／870回戦のシミュレーション合格。
- `tests/api.test.mjs`: 4テストグループ（入力、メソッド・オリジン・トークン・サイズ・SQLエラー処理、静的配信等）合格。DB呼出はスタブ。
- `tests/browser_test.py`: Chromiumスマホ幅390px、主催者＋4名の独立したブラウザコンテキストで一連の大会操作合格。模擬APIを使用。実行する場合は Python PlaywrightとChromiumが必要。Chromiumパスは環境に合わせて修正する。
- `tests/live_test.mjs`: 実環境HTTP・同時更新テスト、未実行。
- JS構文チェック合格。npmレジストリへの接続が不可だったため、依存ライブラリ取得、Wranglerビルド、Neon SQL実行、実権限・同時登録、クラウド負荷、実機動作は未検証。**受入テストは必須**。

## 10. 公式参考資料

- Neonプラン：https://neon.com/docs/introduction/plans
- Neon自動休止・復帰：https://neon.com/docs/introduction/scale-to-zero
- Neon HTTPドライバー：https://neon.com/docs/serverless/serverless-driver
- Neon権限・互換性：https://neon.com/docs/reference/compatibility
- CloudflareとNeon接続：https://developers.cloudflare.com/workers/databases/third-party-integrations/neon/
- Workers Static Assets：https://developers.cloudflare.com/workers/static-assets/binding/
- Workers Secrets：https://developers.cloudflare.com/workers/configuration/secrets/
- Workers料金：https://developers.cloudflare.com/workers/platform/pricing/
- Workers制限：https://developers.cloudflare.com/workers/platform/limits/
