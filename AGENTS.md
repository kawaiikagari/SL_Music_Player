# SL_Music_Player の継続開発

- 正式な保存先は `C:\Users\KawaiiKagari\Documents\GitHub\SL_Music_Player`。日付ディレクトリを作成しない。
- ユーザー指定：PCスキルによる更新は禁止。保存・更新はファイル編集で行う。
- ユーザー指定：コミット以降は人が行う。エージェントはファイルごとの内容・差分・検証結果を確認可能な状態で提示して止める。git add・コミット・タグ作成・push・公開は自動実行しない。
- 作業開始時に `README.md`、`CHANGELOG.md`、`DEVELOPMENT_HISTORY.md` と Git の履歴・作業ツリーを確認する。
- 完全版の本体は `SL_Music_Player.lsl`。既存の `.git`、コミット、タグ、診断スクリプト、テストを保持する。
- 変更内容・理由・検証結果・未確認事項を `DEVELOPMENT_HISTORY.md` に追記する。実装変更は `CHANGELOG.md` にも記録し、未コミットの変更として人の確認に渡す。
- バージョンを更新した場合は本体・README・CHANGELOGの表記をそろえ、タグ名の案を提示する。タグ作成は人が行う。既存タグの付け替えや履歴の書き換えは行わない。
- 文書整理・保存作業だけでプレーヤーのバージョンを上げない。
- v0.1.0〜v0.5.0-beta.1 は保存済み原本から再構成した履歴。実際の当初の開発日時とGit登録日時を混同しない。
- モデル試験は `python -X utf8 tests/test_queue_model.py` と `node tests/test_setlist_model.cjs`。モデル合格とSecond Life実機でのコンパイル・連続再生成功を区別する。
- 現在の最新版は v0.8.0-beta.3。Second Life実機検証前のベータ版として扱う。
- Google Driveへの転送とGitHubへのアップロード・公開は禁止。新しい明示的な指示なしに外部転送しない。
- 音源は別管理。履歴を含まないLSL単体での納品だけで完了扱いにしない。

