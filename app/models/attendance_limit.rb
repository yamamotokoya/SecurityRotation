# 「1日・1現場の出勤は何人まで」の判定。人数は会社のプランで決まる
# (無料プラン FREE_ATTENDANCE_LIMIT 人・個人プラン PERSONAL_ATTENDANCE_LIMIT 人。個人プランは 2026-12-08 より前に
# 申し込んで支払い中の会社だけ。新規受付は終了)。
# お試し中・法人・complimentary の会社には上限が無い(limit が nil)。
class AttendanceLimit
  attr_reader :date, :limit, :organization

  def initialize(date = Current.work_date, organization: Current.organization)
    @date = date
    @organization = organization
    @limit = organization&.attendance_limit
  end

  # 上限に当たったときの、何が止まったかの一文。次にどのプランにすればよいか(法人プラン)と
  # 会社に相談するときの資料は、画面の上の案内(PlanGuide の attendance。flash[:plan_guide] = PLAN_GUIDE)で出す
  def message
    if organization&.personal_paid?
      "個人プランで出勤にできるのは、1日・1現場#{Organization::PERSONAL_ATTENDANCE_LIMIT}人までです。"
    else
      "無料プランで出勤にできるのは、1日・1現場#{Organization::FREE_ATTENDANCE_LIMIT}人までです。"
    end
  end

  # 上限を超えた日に、自動配置や時間割の作成を止めるときの案内(action は「実行」「作成」など)。
  # すでにある時間割の見直し(交代時間の変更・手動での入れ替え)は止めないので、そう添える
  def exceeded_message(action)
    "#{message}出勤を#{limit}人までにしてから#{action}してください。すでにある時間割は、今まで通り見たり手動で直したりできます。"
  end

  # フラッシュに入れる、上限の案内の場面の名前(PlanGuide::KINDS)
  PLAN_GUIDE = "attendance".freeze

  # その日の出勤の人数。勤務を分けた現場でも、勤務で絞らず1日全体の人で数える
  # (同じ人が早番と遅番に入っても1人。作り手の決め 3・4)
  def attending_count = Staff.attending_on(date, shift: :all).count

  # あと count 人を出勤にできるか
  def allows_adding?(count = 1)
    limit.nil? || attending_count + count <= limit
  end

  # この人を(どれかの勤務に)出勤にできるか。その日にもう出勤している人(ほかの勤務)は人数が増えないので、いつでも付けられる
  def allows_staff?(staff)
    limit.nil? || Staff.attending_on(date, shift: :all).exists?(staff.id) || allows_adding?
  end

  # お試し中に上限を超えて出勤を付けた日など、すでに上限を超えているか
  def exceeded?
    limit.present? && attending_count > limit
  end

  # この班の時間割を作ると「一から作る」ことになり、上限で止めるべきか。
  # その日のメンバーがいて、その日の時間割がまだ無い班だけ(had_slots は作り直す前に控えた時間割の有無)。
  # メンバーのいない班は作っても何もできないので、止めたことにしない
  def blocks_new_schedule?(group, had_slots: group.slots_on(date).exists?)
    !had_slots && group.staffs_on(date).exists? && exceeded?
  end
end
