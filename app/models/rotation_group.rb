class RotationGroup < ApplicationRecord
  enum :rotation_type, { single_post: 0, multi_post: 1, fixed: 2 }

  def rotation_type_text
    case rotation_type
    when "single_post" then "単独配置"
    when "multi_post"  then "循環ローテーション"
    when "fixed"       then "固定配置"
    else rotation_type
    end
  end

  has_many :rotation_group_posts, dependent: :destroy
  has_many :posts, through: :rotation_group_posts

  has_many :rotation_group_staffs, dependent: :destroy
  has_many :staffs, through: :rotation_group_staffs

  has_many :schedule_slots, dependent: :destroy

  has_many :rotation_group_time_rules, dependent: :destroy
  accepts_nested_attributes_for :rotation_group_time_rules, allow_destroy: true, reject_if: :all_blank

  validates :name, presence: true
  validates :slot_duration_minutes, presence: true, numericality: { greater_than: 0 }
end
