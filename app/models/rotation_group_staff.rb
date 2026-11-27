class RotationGroupStaff < ApplicationRecord
  include ScopedThroughParent
  scoped_through :rotation_group

  belongs_to :rotation_group
  belongs_to :staff

  # ★ 追加: 日付(work_date)の指定が無ければ、編集中の日付として扱う
  attribute :work_date, :date, default: -> { Current.work_date }

  # ■ 来る時刻(arrival_minute。ROADMAP 2-14 の3・案A。RotationScheduleGenerator の先頭)
  # 当日の朝に足した人が来る時刻(勤務日の0時からの分。夜勤の翌2:00 は 26 * 60)。null は最初のコマから。
  # その日のメンバーの行に持つので、翌日には持ち越さない。ローテーションから外す(行を消す)と一緒に消える。
  # 休憩回しを共有する班では、同じ人がその日まとまりのいくつかの班のメンバーになる(行が増えたり、入れ替わったりする)ので、
  # まとまりの班の行から人ごとに読み(arrivals_on)、メンバーを書き直したあとで、まとまりの班の行へ書き戻す(restore_arrivals!)。
  # 昼の班と夜勤の班はまとまりにならない(勤務時間が重ならない)ので、夜勤の来る時刻が昼の班の行に書かれることはない
  # (一括作成は人を1つの班にだけ配るので、その日の全部の班から読んで、作った班へ書き戻す)

  # その日の来る時刻({ スタッフID => 分 })。group_ids を渡せば、その班の行だけ読む
  # (同じ人が昼の班と夜勤の班の両方にいても、ほかの班の来る時刻を混ぜない)。同じ人に行がいくつかあれば、遅いほう
  def self.arrivals_on(date, group_ids: nil)
    rows = where(work_date: date).where.not(arrival_minute: nil)
    rows = rows.where(rotation_group_id: group_ids) if group_ids
    rows.group(:staff_id).maximum(:arrival_minute)
  end

  # メンバーを書き直したあと、来る時刻を、その人の行へ書き戻す。group_ids を渡せば、その班の行だけに書く
  # (休憩回しを共有するまとまりの中で行が班をまたいで入れ替わっても戻せるように、まとまりの班を渡す)
  def self.restore_arrivals!(date, arrivals, group_ids: nil)
    arrivals.each do |staff_id, minute|
      rows = where(work_date: date, staff_id:).where("arrival_minute IS NULL OR arrival_minute <> ?", minute)
      rows = rows.where(rotation_group_id: group_ids) if group_ids
      rows.update_all(arrival_minute: minute)
    end
  end

  # 来る時刻の知らせの文(「「加藤」さんは13:00から来ます」の頭の部分)
  def self.arrival_text(staff, minute) = "「#{staff.name}」さんは#{ShiftClock.label(minute)}から来"
end
