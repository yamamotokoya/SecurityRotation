# 無料プランの「1日・1現場の出勤は FREE_ATTENDANCE_LIMIT 人まで」の判定。
# お試し中・支払い済み・complimentary の会社には上限が無い(limit が nil)。
class AttendanceLimit
  attr_reader :date, :limit

  def initialize(date = Current.work_date, organization: Current.organization)
    @date = date
    @limit = organization&.attendance_limit
  end

  def self.message
    "無料プランで出勤にできるのは1日#{Organization::FREE_ATTENDANCE_LIMIT}人までです。" \
      "月#{Organization::MONTHLY_PRICE_YEN}円のプランで人数の上限がなくなります。"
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
end
