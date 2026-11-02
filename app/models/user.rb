class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy
  belongs_to :organization
  # 現場の責任者(manager)が担当する現場。管理者(admin)は会社の全現場を触れるので使わない
  has_many :site_memberships, dependent: :destroy
  has_many :sites, through: :site_memberships

  # admin: 会社の管理者(全現場・会社の設定)/ manager: 現場の責任者(担当の現場だけ)
  enum :role, { admin: "admin", manager: "manager" }, validate: true

  normalizes :email_address, with: ->(e) { e.strip.downcase }
  validates :email_address, presence: true, uniqueness: true

  def role_text = admin? ? "管理者" : "現場の責任者"

  # このユーザーが見て触れる現場
  def accessible_sites
    admin? ? organization.sites : sites.where(organization:)
  end
end
