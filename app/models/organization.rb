# 契約・支払いの単位になる会社。現場・ユーザー・スタッフの名簿・資格を持つ
class Organization < ApplicationRecord
  has_many :sites, dependent: :destroy
  has_many :users, dependent: :destroy
  has_many :staffs, -> { unscope(where: :organization_id) }, dependent: :destroy
  has_many :qualifications, -> { unscope(where: :organization_id) }, dependent: :destroy

  validates :name, presence: true
end
