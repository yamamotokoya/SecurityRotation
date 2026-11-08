# 時間割を作る単位になる現場。配置場所・グループ・出勤などは現場ごとに持つ
#
# ■ スタッフの評価の目安(現場ごと。スタッフの画面で変える)
# 評価 S〜D のうち A・B・C は、この現場で実際に出勤した日数で自動で決まる(くわしくは Staff の先頭)。
# - grade_b_days(既定 30日): 出勤日数がこの日数以上で「B 仕事にも慣れてきた」
# - grade_a_days(既定 90日): 出勤日数がこの日数以上で「A 一人前」
# - grade_drop_gap_days(既定 90日): 前の出勤からこの日数以上あいたら、自動の評価を1段下げる。
#   手で付けた人も含め、この日数以上あいて出勤した人には「久しぶり」の札を出す
# 現場の広さや覚えることの多さで変わるので、現場ごとに決められるようにしている。
class Site < ApplicationRecord
  belongs_to :organization
  has_many :site_memberships, dependent: :destroy
  has_many :site_staffs, dependent: :destroy
  has_many :staffs, through: :site_staffs

  # 現場ごとのデータは default_scope で今の現場に絞られるので、消すときは
  # destroy_with_data! でこの現場に切り替えてから消す
  with_options dependent: :destroy do
    has_many :posts
    has_many :rotation_groups
    has_many :ng_pairs
    has_many :day_templates
    has_many :work_days
    has_many :work_histories
  end
  # 時間割の記録(ScheduleRecordDay)・変更の記録・その日のメモ。書き換えない記録なので、
  # 現場を消すときだけ、まとめて消す(記録が先、書き写しの印があと)
  with_options dependent: :delete_all do
    has_many :schedule_records
    has_many :schedule_record_days
    has_many :schedule_change_logs
    has_many :day_notes
  end

  validates :name, presence: true
  # スタッフ一覧の既定の並び順
  validates :staff_sort, inclusion: { in: StaffListOrder::KEYS.keys }
  validates :grade_b_days, :grade_a_days,
    numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 3650 }
  # 短すぎると、少し休んだだけで評価が下がるので、1週間より短くはしない
  validates :grade_drop_gap_days,
    numericality: { only_integer: true, greater_than_or_equal_to: 7, less_than_or_equal_to: 3650,
                    message: "は7日から3650日の間で入れてください" }
  validate do
    if grade_b_days.present? && grade_a_days.present? && grade_b_days >= grade_a_days
      errors.add(:base, "「A」の日数は、「B」の日数より多くしてください")
    end
  end

  # 現場と、その中のデータ(配置場所・時間割・出勤など)をすべて消す。会社の名簿のスタッフは残す
  def destroy_with_data!
    Current.set(site: self) { destroy! }
  end
end
