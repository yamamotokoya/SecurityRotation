# 時間割を作る単位になる現場。配置場所・グループ・出勤などは現場ごとに持つ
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

  validates :name, presence: true
  # スタッフ一覧の既定の並び順
  validates :staff_sort, inclusion: { in: StaffListOrder::KEYS.keys }

  # 現場と、その中のデータ(配置場所・時間割・出勤など)をすべて消す。会社の名簿のスタッフは残す
  def destroy_with_data!
    Current.set(site: self) { destroy! }
  end
end
