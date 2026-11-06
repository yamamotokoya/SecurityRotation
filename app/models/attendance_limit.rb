# 「1日・1現場の出勤は何人まで」の判定。人数は会社のプランで決まる
# (無料プラン FREE_ATTENDANCE_LIMIT 人・個人プラン PERSONAL_ATTENDANCE_LIMIT 人)。
# お試し中・法人・complimentary の会社には上限が無い(limit が nil)。
class AttendanceLimit
  attr_reader :date, :limit, :organization

  def initialize(date = Current.work_date, organization: Current.organization)
    @date = date
    @organization = organization
    @limit = organization&.attendance_limit
  end

  # 上限に当たったときの案内。プランごとに、次にどのプランにすればよいかを出す
  def message
    if organization&.personal_paid?
      "個人プランで出勤にできるのは1日#{Organization::PERSONAL_ATTENDANCE_LIMIT}人までです。" \
        "それより多い現場は、法人プラン（1事業所ごとに月#{yen(Organization::CORPORATE_MONTHLY_PRICE_YEN)}円）で人数の上限がなくなります。"
    else
      "無料プランで出勤にできるのは1日#{Organization::FREE_ATTENDANCE_LIMIT}人までです。" \
        "月#{yen(Organization::MONTHLY_PRICE_YEN)}円の個人プランなら1日#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで、" \
        "法人プランなら人数の上限なしで使えます。"
    end
  end

  # 上限を超えた日に、自動配置や時間割の作成を止めるときの案内(action は「実行」「作成」など)
  def exceeded_message(action)
    "#{message}出勤を#{limit}人までにしてから#{action}してください。"
  end

  def attending_count = Staff.attending_on(date).count

  # あと count 人を出勤にできるか
  def allows_adding?(count = 1)
    limit.nil? || attending_count + count <= limit
  end

  # お試し中に上限を超えて出勤を付けた日など、すでに上限を超えているか
  def exceeded?
    limit.present? && attending_count > limit
  end

  private

  def yen(amount) = amount.to_fs(:delimited)
end
