# スタッフからの報告(匿名可)。面と向かっては言いにくい小さな気がかりを、スタッフが共有リンクの
# 画面からログインなしで責任者に送る。くわしい仕様は StaffReport の先頭。
# - staff_reports_enabled: 現場ごとの受け付けのオン・オフ。報告が多くなりすぎることもあるので、初めはオフ
# - ip_digest: 送り元の IP アドレスそのものではなく、鍵付きのハッシュ。10分に3件までの数え上げにだけ使い、
#   30日たったら消す(ForgetStaffReportIpsJob)
# - work_date: どの日の時間割のリンクから送られたか
# - checked_at / checked_by_email: 責任者が「確認した」の印を付けた日時と、付けた人
class CreateStaffReports < ActiveRecord::Migration[8.1]
  def change
    add_column :sites, :staff_reports_enabled, :boolean, default: false, null: false

    create_table :staff_reports do |t|
      t.references :site, null: false, foreign_key: true, index: false
      t.text :body, null: false
      t.string :reporter_name
      t.date :work_date
      t.string :ip_digest
      t.datetime :checked_at
      t.string :checked_by_email
      t.timestamps
    end
    add_index :staff_reports, %i[site_id created_at]
    add_index :staff_reports, %i[site_id ip_digest created_at]
  end
end
