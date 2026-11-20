class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy
  belongs_to :organization
  # 現場の責任者(manager)が担当する現場。管理者(admin)は会社の全現場を触れるので使わない
  has_many :site_memberships, dependent: :destroy
  has_many :sites, through: :site_memberships
  # 使っている人の声(Feedback の先頭)。ユーザーを消しても声は残す
  has_many :feedbacks, dependent: :nullify

  # admin: 会社の管理者(全現場・会社の設定)/ manager: 現場の責任者(担当の現場だけ)
  enum :role, { admin: "admin", manager: "manager" }, validate: true

  # メールアドレスの確認のリンク。アドレスを変えると古いリンクは使えなくなる
  generates_token_for :email_verification, expires_in: 3.days do
    email_address
  end

  # 試用中の案内メールを止めるリンク(TrialMailDelivery の先頭)。ログインせずに開くので署名つき。
  # 期限は付けない(古い案内メールからでも止められるように)
  generates_token_for :trial_mail_stop

  normalizes :email_address, with: ->(e) { e.strip.downcase }
  validates :email_address, presence: true, uniqueness: true
  validate :primary_admin_stays_admin, on: :update

  def role_text = admin? ? "管理者" : "現場の責任者"
  def email_verified? = email_verified_at.present?
  def trial_mails_stopped? = trial_mails_stopped_at.present?

  # このユーザーが見て触れる現場。お試しのあとの個人プランは、使える現場(Organization#usable_sites)だけ
  def accessible_sites
    usable = organization.usable_sites
    admin? ? usable : usable.where(id: sites.select(:id))
  end

  # ログインできるか。お試しのあとの個人プランは、いちばん先に作った管理者だけ(Organization の先頭)
  def login_allowed? = organization.user_usable?(self)

  private

  # 個人プランで、いちばん先に登録した管理者(申し込んだ本人)は、管理者のまま(Organization の先頭)
  def primary_admin_stays_admin
    return unless will_save_change_to_role? && manager? && role_was == "admin"
    return unless organization&.personal? && organization.primary_admin_id == id

    errors.add(:base, "申し込んだ管理者（いちばん先に登録した管理者）は、個人プランでは現場の責任者に変えられません。")
  end
end
