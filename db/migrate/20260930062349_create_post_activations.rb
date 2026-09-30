class CreatePostActivations < ActiveRecord::Migration[8.1]
  def up
    create_table :post_activations do |t|
      t.references :post, null: false, foreign_key: true
      t.date :active_date, null: false

      t.timestamps
    end
    add_index :post_activations, [ :post_id, :active_date ], unique: true

    # 既存の配置場所は、これまで「登録＝本日も必要」として自動的に扱われて
    # いた。この仕様変更で今日から急に「本日不要」扱いになって自動配置画面
    # から消えてしまわないよう、移行時点で本日ぶんの有効化を作成しておく。
    # (以降に新規登録するポストは、明示的にトグルするまで本日不要のまま)
    # ★ SQLite組み込みの DATE('now') はUTC基準になりズレる可能性があるため、
    # アプリのタイムゾーン(Time.zone)基準の Date.current を明示的に使う。
    today = connection.quote(Date.current.to_s)
    execute <<~SQL
      INSERT INTO post_activations (post_id, active_date, created_at, updated_at)
      SELECT id, #{today}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP FROM posts
    SQL
  end

  def down
    drop_table :post_activations
  end
end
