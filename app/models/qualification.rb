# 資格(警備なら「施設警備2級」などの検定)。スタッフが持つ資格と、
# ポストごとに必要な有資格者の人数の両方から参照する。
class Qualification < ApplicationRecord
  include OrganizationScoped
  include DemoLimited
  demo_limit 20, "資格", "つ"
  has_many :staff_qualifications, dependent: :destroy
  has_many :staffs, through: :staff_qualifications
  has_many :post_qualification_requirements, dependent: :destroy

  before_validation { self.name = name.to_s.strip }
  validates :name, presence: true, uniqueness: { scope: :organization_id }
end
