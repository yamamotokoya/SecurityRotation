# トラブル報告(法人プランだけ)。現場で起きたことを、会社の管理者と現場の責任者が同じページで見る。
# くわしい仕様は TroubleReport の先頭。
# - category: 区分(trouble・accident・injury・lost_person・other)
# - occurred_at: 起きた日時 / location: 場所(配置場所の名前か、自由に書いた場所。配置場所を消しても残るよう文字で持つ)
# - user_id / author_email / author_role: 書いた人。ユーザーを消しても、メールと立場の文字は残る(user_id は空になる)
# - staff_report_id: スタッフからの報告から上げたときの、元の報告。元を消すと空になる
# - checked_at / checked_by_email: 会社の管理者が「確認しました」を押した日時と、押した人
# 写真は Active Storage(active_storage_attachments)に、コメントは trouble_report_comments に持つ
class CreateTroubleReports < ActiveRecord::Migration[8.1]
  def change
    create_table :trouble_reports do |t|
      t.references :site, null: false, foreign_key: true, index: false
      t.string :category, null: false
      t.datetime :occurred_at, null: false
      t.string :location
      t.text :body, null: false
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :author_email, null: false
      t.string :author_role, null: false
      t.references :staff_report, foreign_key: { on_delete: :nullify }
      t.datetime :checked_at
      t.string :checked_by_email
      t.timestamps
    end
    add_index :trouble_reports, %i[site_id created_at]

    create_table :trouble_report_comments do |t|
      t.references :trouble_report, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :author_email, null: false
      t.string :author_role, null: false
      t.text :body, null: false
      t.timestamps
    end
  end
end
