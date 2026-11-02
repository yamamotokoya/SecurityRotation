# 時間割を作る単位になる現場。配置場所・グループ・出勤などは現場ごとに持つ
class Site < ApplicationRecord
  belongs_to :organization
  has_many :site_memberships, dependent: :destroy
  has_many :site_staffs, dependent: :destroy
  has_many :staffs, through: :site_staffs

  # 現場を消すときに、中のデータもまとめて消す(default_scope を外して、この現場の分を引く)
  with_options dependent: :destroy do
    has_many :posts, -> { unscope(where: :site_id) }
    has_many :rotation_groups, -> { unscope(where: :site_id) }
    has_many :ng_pairs, -> { unscope(where: :site_id) }
    has_many :day_templates, -> { unscope(where: :site_id) }
    has_many :work_days, -> { unscope(where: :site_id) }
    has_many :work_histories, -> { unscope(where: :site_id) }
  end

  validates :name, presence: true
end
