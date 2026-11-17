# 責任者が現場ごと・日付ごとに書く一言メモ(例「13時に正面ゲートで来場者とトラブル、鈴木さん対応」)。
# 時間割の画面と記録の画面から書ける。書き写しのあとでも書き足せる。
# 記録として残すので、書いたメモは直したり消したりせず、書き足していく(書いた人と時刻も残す)
class DayNote < ApplicationRecord
  include SiteScoped
  include DemoLimited
  demo_limit 100, "その日のメモ", "件"

  BODY_LIMIT = 500

  validates :work_date, presence: true
  validates :body, presence: { message: "を入れてください" }, length: { maximum: BODY_LIMIT }

  def readonly? = persisted? || super

  def writer = user_email.presence || "不明"
end
