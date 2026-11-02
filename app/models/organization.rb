# 契約・支払いの単位になる会社。現場・ユーザー・スタッフの名簿・資格を持つ
#
# プラン:
# - personal: 個人で申し込んだ人。最初の TRIAL_DAYS 日は上限なしで試せ、そのあとは
#   支払えば上限なし、払わなければ1日の出勤 FREE_ATTENDANCE_LIMIT 人までの無料プラン
# - complimentary: サービスの持ち主など。上限なし・支払いなし
class Organization < ApplicationRecord
  TRIAL_DAYS = 30
  FREE_ATTENDANCE_LIMIT = 10
  MONTHLY_PRICE_YEN = 500
  PERSONAL_SITE_LIMIT = 1
  # 支払いが済んでいるとみなす Stripe の状態(past_due は支払いの再試行中の猶予)
  PAID_STATUSES = %w[active trialing past_due].freeze

  has_many :sites, dependent: :destroy
  has_many :users, dependent: :destroy
  has_many :staffs, -> { unscope(where: :organization_id) }, dependent: :destroy
  has_many :qualifications, -> { unscope(where: :organization_id) }, dependent: :destroy

  enum :plan, { personal: "personal", complimentary: "complimentary" }, validate: true

  validates :name, presence: true

  def self.start_personal_trial(name:)
    new(name:, plan: "personal", trial_ends_at: TRIAL_DAYS.days.from_now)
  end

  def in_trial? = personal? && trial_ends_at.present? && trial_ends_at.future?
  def paid? = PAID_STATUSES.include?(subscription_status)

  # 人数の上限なしで使えるか
  def full_access? = complimentary? || in_trial? || paid?

  # 1日・1現場に出勤にできる人数。上限が無ければ nil
  def attendance_limit = full_access? ? nil : FREE_ATTENDANCE_LIMIT

  # 無料プラン(お試しが終わって支払いが無い)
  def free_tier? = personal? && !full_access?

  def trial_days_left
    return 0 unless in_trial?

    ((trial_ends_at - Time.current) / 1.day).ceil
  end

  def site_limit = personal? ? PERSONAL_SITE_LIMIT : nil
  def can_add_site? = site_limit.nil? || sites.count < site_limit
end
