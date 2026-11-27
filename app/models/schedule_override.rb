# 時間割のマスの変更(2026-11-26。作り手の決め。前の ✎ の例外配置を、ずっと簡単にしたもの)。
# 時間割の［編集する］で、ある人のある時刻のマスを押して、次のどちらかに変える(ScheduleSlotsController#change):
# - 休憩(slot_type: rest)
# - その時刻に「必要な時間」が登録されている配置場所(slot_type: duty・post。Post の先頭の「必要な時間」)
# 「元に戻す」で行を消すと、自動の配置に戻る。
# ■ 決まり
# - 変えたマスは、作り直しても残す(人を足して組み直す・交代時間を変える・［この配置で時間割を作り直す］など)。
#   ［配置から時間割まで作る］(DailyPlanBuilder。配置からやり直す)では、その日の変更を持ち越さない
# - 時間割を作るときは、その人のその時刻を変更どおりにする(RotationScheduleGenerator・SharedReliefScheduler)。
#   ローテーションをまたいでも人で引く(休憩回しを共有する日は、人のコマがほかのローテーションの表に入ることがあるため)
# - 抜けた元の配置場所はだれも入れず、空けたままにする(前の「埋める／空けたまま」の選択は作らない)。
#   空ける配置場所(vacated_post_id)は、変えたときに入っていた配置場所を書き、作り直すときにその時の持ち場で書き直す
#   (休憩回しを共有する日の休憩回しの人は、書いておいた配置場所の席を空ける)。表では「空き」ではなく「（休憩で空き）」と出す
# - 来る時刻(RotationGroupStaff の先頭)より前のコマは変えない
# - 同じ人・同じ日・同じ時刻の変更は1つ(ローテーションをまたいでも)。変えるときは前の行を消してから作る
# 2026-11-21 より前の ✎ の行(待機・fill_original を使ったもの)も、休憩・配置場所の変更として読む(fill_original は見ない)
class ScheduleOverride < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  attribute :start_time, WallClockTime.new
  attribute :work_date, :date, default: -> { Current.work_date }

  belongs_to :rotation_group
  belongs_to :staff
  belongs_to :post, optional: true

  enum :slot_type, { duty: 0, rest: 1, standby: 2 }

  validates :start_time, presence: true
  validates :post_id, presence: true, if: :duty?

  # 夜勤の翌日のコマの変更は next_day が true(時刻は「02:00」のまま。ShiftClock の先頭)
  def start_minute = ShiftClock.with_next_day(start_time, next_day)

  # 休憩のほうへ変えたか(前の ✎ の「待機」も休憩と同じに数える)
  def off_duty? = rest? || standby?

  # その日の変更({ [スタッフID, 勤務日の0時からの分] => 変更 })。staff_ids で絞る
  def self.by_staff_minute(date, staff_ids)
    where(work_date: date, staff_id: staff_ids).to_a.index_by { |change| [ change.staff_id, change.start_minute ] }
  end
end
