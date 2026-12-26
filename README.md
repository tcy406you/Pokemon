# ポケカ大会マネージャー Ver.3.3（Neon＋Cloudflare）

## 変更内容
- 主催者の操作履歴と全体累積分析のメニューを廃止。既存の監査ログは消さず、管理操作を内部で記録する（旧APIは移行互換のため維持）。参加者の個人累積戦績・先攻後攻分析は維持。
- 大会URL・QRを独立したタブに修正。主催者メニューの選択表示と画面を同期。QRタブに他の内容を表示しない。
- 既存ユーザーの一括選択は検索付きモーダル（画面内スクロール）。選択結果を入力済みの参加者へ追加する。
- ユーザー削除：主催者限定。Twitter IDの確認入力が必要。準備・開催中の大会に参加登録されているユーザーは削除不可。アカウント、セッション、アカウント別ログイン試行制限を削除。大会当時の名前・ID・戦績は履歴スナップショットとして保持。同一Twitter IDを再登録した場合は別ユーザーとなり、過去の本人戦績にはアクセスできない。
- 大会削除：主催者限定、終了・中止済みのみ。大会名の確認入力、最新revisionが必要。大会データを削除し、当該大会分を戦績集計から除外する。アカウント・他大会は保持。既存の監査記録は保持。
- 強制終了：準備・開催中を「中止済み」にして自動アーカイブ。タイマー停止、結果の追加不可。通常の順位発表、個人累積、大会別デッキ分析から除外。中止時点のJSONを主催者が保存可能。大会管理の選択欄から中止済み大会を選べる。
- 大会別デッキ分析：主催者が終了済み大会を選択した時に表示。使用率は登録人数を分母（未登録・棄権含む）、勝率は実対戦数を分母（引分含む、不戦勝・未確定除外）。前後空白を除いた同名デッキを合算。表記揺れ・大文字小文字は別扱い。同名対決は双方分集計。試合なしの勝率は「—」。
- 最大32人、従来のスイスドロー、パスワード維持、既存CSV入力、タイマー、対戦卓変更、結果登録、個人戦績などは維持。

## スマホでのアップデート（Ver.3.2から）

### 1. 本番の準備
本番開催中はアップデートしない。未保存の大会を終了・アーカイブ。誤って開催中の大会が残っていて正常終了できない場合はこの手順を続けない。旧Ver.3.2の `setup.sql` や `migrate_v32.sql` は実行不要。GitHubの現在のコミットIDを控える。

Neonの `production` から `v32-backup-before-v33` を作成（Branch data and schema、自動削除なしまたは十分な期間）。さらに別の検証用 `v33-migration-test` を同じproductionから作成。既存のv31-backupは今回の復旧用ではない。バックアップは同一プロジェクト内のコピーで、独立した外部バックアップではない。可能なら大会JSONも保存。Branch上限を確認し、空きがなければ古い不要な検証Branchだけを確認して整理する。本番の接続先とCloudflareのDATABASE_URLは変更しない。

### 2. 検証用BranchでのDB検証
SQL Editorの接続先を `v33-migration-test` / `neondb` / `neondb_owner` にする。
1. `db/verify_v33.sql`（配布TXTも同内容）を実行、5列を保存する。パスワード本体・ハッシュは表示せず、アカウント全体とイベント全体の指紋を比較する。更新中は操作しない。同一セッション設定で比較する。
2. `db/migrate_v33.sql` の全文を貼り付けてRun。最後のCOMMITが正常終了し、途中にエラーがないことを確認。履歴の長さ制限の警告は、実行SQLの切り捨てではない。
3. `db/smoke_v33.sql` を実行。DOとROLLBACKの結果を確認。PASS NOTICEが表示されれば確認。NOTICE非表示の場合、DOの正常終了を確認。既存機能のDB回帰試験として必要に応じ `db/smoke_v32.sql` も検証Branchで実行する。検証SQLはROLLBACKするが、identityシーケンスは消費される。
4. 再び `verify_v33.sql` を実行し、5列が更新前と一致することを確認。違いがある、またはエラーが出た場合は本番更新しない。

### 3. 本番DB更新
利用者に更新中の操作を控えてもらう。productionの接続先を明示確認し、`verify_v33.sql`、`migrate_v33.sql`（COMMIT確認）、`verify_v33.sql` の順で実行。件数・指紋が同じであることを確認。検証用SQLは本番では原則実行不要。復旧用Branchは変更しない。DBの差分は関数更新のみで、マイグレーション自体では既存行を変更・削除しない。

### 4. GitHubへのコード更新
前回のPokemonリポジトリを使用。ChromeのPC版サイトで `pokeca_tournament_v33_neon.zip` をアップロード・コミットし、Codespacesを開く。ターミナルで以下を実行。

```bash
pwd
git branch --show-current
git status --short
```

main、作業ディレクトリ /workspaces/Pokemon、未コミット変更なしを確認。既存Codespaceなら `git pull --ff-only` で同期する。ZIPだけのアップロードで自動デプロイが走る場合があるが、その時点のコードは旧版。次のコマンドで新規一時ディレクトリに展開し、今回の変更ファイルのみコピーする（既存wrangler.jsoncやその他ローカル変更は上書きしない）。

```bash
u=$(mktemp -d) &&
unzip -o pokeca_tournament_v33_neon.zip -d "$u" &&
(for f in db/migrate_v33.sql db/smoke_v33.sql db/verify_v33.sql site/app.js site/extras.js site/index.html site/style.css src/api.mjs package.json tests/features.test.js tests/api.test.mjs tests/browser_test.py README.md TEST_REPORT.md; do cp "$u/pokeca_neon/$f" "$f" || exit 1; done) &&
node -p "require('./package.json').version" &&
npm run check && npm test
```

3.3.0表示、テスト合格を確認。コピーエラーがある場合は中止し確認。GitHubへコミットする前に次を実行する。

```bash
git status --short
git add db/migrate_v33.sql db/smoke_v33.sql db/verify_v33.sql site/app.js site/extras.js site/index.html site/style.css src/api.mjs package.json tests/features.test.js tests/api.test.mjs tests/browser_test.py README.md TEST_REPORT.md
git --no-pager diff --cached --name-status
```

意図しないファイル・秘密情報がないことを確認してから実行。

```bash
git commit -m "Upgrade Pokeca Tournament Manager to v3.3" && git push origin main
```

CloudflareのWorkers & Pages → pokeca-tournament-neon → Buildsで最新コミットの成功を確認。公開URL・Secretは変更不要。ブラウザを再読み込みし、Ver.3.3表示を確認。

### 5. 実環境の受入試験
- 以前の管理者・参加者パスワードでログイン、既存の大会と戦績が閲覧できる。
- 主催者は大会管理、ユーザー管理、QRの3タブ。QR表示時に大会やユーザー情報が混在しない。
- 既存ユーザーを選択ポップアップから検索・追加、閉じると元の入力内容が保持される。
- テスト用2～4名で同名デッキを登録、通常終了後の使用率・勝率を確認。既存の実大会は削除しない。
- 別のテスト大会を開催し途中で強制終了。中止済み、タイマー停止、新規大会作成可能、個人累積に追加されないことを確認。
- テスト大会削除後に参加者アカウントが残ることを確認。
- テスト専用ユーザーを削除し、旧PW/セッションでアクセスできないこと、他大会の履歴が維持されることを確認。
- 32名対応、QRアクセス、先攻後攻、既存結果登録も必要に応じて再確認。

削除機能の受入試験は本番で利用しているユーザー・大会を対象にしない。復旧用Branchは受入確認完了後まで維持する。失敗時は再実行・手動DROP・接続先変更をせず、エラーと最新コミットを確認する。GitHub旧版に戻す場合はDB関数の互換性を確認する。中止状態を旧版UIでは正しく扱えないため、新機能使用後の単純なコードの巻き戻しは避ける。
