# 動画ごとの印(utm_content。例: ?utm_source=x&utm_content=v3)を数える(DailyPageVisit・FirstTouch の先頭)。
# - daily_page_visits: utm_content の列を足す。既存の行は空文字(印なし)のまま。
#   1日・ページ・来た元・utm_source・utm_content ごとに1行にするため、ユニーク索引に utm_content を足して作り直す
#   (既存の行は utm_content がみな空なので、作り直しても重なる行は出ない)
# - organizations・corporate_applications: はじめて来たときの utm_content を残す列(無ければ NULL)
class AddUtmContentToVisitsAndSignups < ActiveRecord::Migration[8.1]
  def up
    add_column :daily_page_visits, :utm_content, :string, null: false, default: ""
    remove_index :daily_page_visits, name: "index_daily_page_visits_unique"
    add_index :daily_page_visits, %i[date page source utm_source utm_content], unique: true, name: "index_daily_page_visits_unique"

    add_column :organizations, :first_touch_content, :string
    add_column :corporate_applications, :first_touch_content, :string
  end

  def down
    remove_column :corporate_applications, :first_touch_content
    remove_column :organizations, :first_touch_content

    # 元の索引に戻す前に、utm_content だけが違う行を1行にまとめる
    execute <<~SQL
      INSERT INTO daily_page_visits (date, page, source, utm_source, utm_content, visitors, views)
      SELECT date, page, source, utm_source, '', SUM(visitors), SUM(views) FROM daily_page_visits
      WHERE utm_content <> '' GROUP BY date, page, source, utm_source
      ON CONFLICT (date, page, source, utm_source, utm_content)
      DO UPDATE SET visitors = visitors + excluded.visitors, views = views + excluded.views
    SQL
    execute "DELETE FROM daily_page_visits WHERE utm_content <> ''"
    remove_index :daily_page_visits, name: "index_daily_page_visits_unique"
    remove_column :daily_page_visits, :utm_content
    add_index :daily_page_visits, %i[date page source utm_source], unique: true, name: "index_daily_page_visits_unique"
  end
end
