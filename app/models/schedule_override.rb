# 「基本は巡回順序通りだが、特定の時間だけ例外の配置場所（または休憩）に
# したい」を実現するための永続的な例外ルール。RotationGroupTimeRule
# (交代時間の例外)と同じ考え方で、スタッフ×時間帯を指定して固定する。
#
# 時間割の再生成（一括生成・設定変更・巡回順序変更など）のたびに
# RotationScheduleGenerator が参照し、該当するスタッフ・時間帯のコマだけを
# 通常の巡回順序の代わりにこの内容（配置場所 or 休憩）へ差し替える。
#
# ■ 抜けた元の配置場所(fill_original)
# 例外にした人が、本来その時間に入るはずだった配置場所(元の配置場所)を、ほかの人で埋めるか、空けたままにするか。
# 現場では、その時間は元の配置場所が要らないこともある(班長の声)。
# - nil(既定。これまでの例外配置はすべて nil): 今までどおり。班をまたいで休憩回しを共有する班・「配置場所は固定」の班は
#   休憩回しの人で埋め、班の中だけで回す班は埋めない(空く)
# - true(埋める): 班の中だけで回す班でも、その時間に休憩中の人から1人を元の配置場所へ入れる
#   (RotationScheduleGenerator#fill_vacated!。共有・固定の班は今までどおり埋める)
# - false(空けたまま): どの班でも埋めない。その時間はその配置場所が要らないという判断なので、
#   人数の知らせ(SharedReliefScheduler.stay_warnings)で「人が足りない」とは扱わない。休憩を回す人数もその分増える。
#   資格・経験者の知らせは、人が入っていない時間を元から数えない
# 時間割を作り直しても(交代時間の変更など)残る。✎ で例外を選び直しても、"1"・"0" を送らなければ前の値を残す。
# 通常のローテーション順に戻す(例外を消す)と元どおり。2人の1日を入れ替えると(StaffDaySwap)、例外と一緒に相手へ写る
# (相手のその時間の元の役割が休憩なら、抜ける配置場所が無いので効かない)
class ScheduleOverride < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  attribute :start_time, WallClockTime.new

  belongs_to :rotation_group
  belongs_to :staff
  belongs_to :post, optional: true

  # ★ 追加: 日付(work_date)の指定が無ければ、編集中の日付として扱う
  attribute :work_date, :date, default: -> { Current.work_date }

  # duty: 特定の配置場所に固定する例外（既定）
  # rest: 巡回順序を無視して休憩に固定する例外
  enum :slot_type, { duty: 0, rest: 1, standby: 2 }

  validates :start_time, presence: true
  # 同じ人・同じ班・同じ日・同じ時刻の例外は1つ(データベースの一意の索引と同じ組)
  validates :staff_id, uniqueness: { scope: [ :rotation_group_id, :work_date, :start_time ] }

  # 夜勤の翌日のコマの例外は next_day が true(時刻は「02:00」のまま。ShiftClock の先頭)。
  # 時間割を作るときは、勤務日の0時からの分でコマと突き合わせる
  def start_minute = ShiftClock.with_next_day(start_time, next_day)
  validates :post_id, presence: true, if: :duty?

  # 元の配置場所を空けたままにする例外か
  def keep_open? = fill_original == false

  # 元の配置場所をほかの人で埋めると決めた例外か(nil は今までどおり)
  def fill_original? = fill_original == true
end
