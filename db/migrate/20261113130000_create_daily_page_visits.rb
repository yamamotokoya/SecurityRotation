# 紹介ページ(LP)・申し込みの画面などを見た人の、日ごとの集計(DailyPageVisit の先頭)。
# 1人ずつの記録(IP アドレス・閲覧の履歴)は持たない。日付・ページ・来た元ごとの人数と回数だけ
class CreateDailyPageVisits < ActiveRecord::Migration[8.1]
  def change
    create_table :daily_page_visits do |t|
      t.date :date, null: false
      t.string :page, null: false                  # landing / signup / apply
      t.string :source, null: false, default: ""   # 来る前のサイトのホスト名。direct(直接)・internal(サイト内)
      t.string :utm_source, null: false, default: "" # リンクに付けた utm_source(無ければ空)
      t.integer :visitors, null: false, default: 0 # その日はじめて見た人の数
      t.integer :views, null: false, default: 0    # 開かれた回数
    end
    add_index :daily_page_visits, %i[date page source utm_source], unique: true, name: "index_daily_page_visits_unique"
  end
end
