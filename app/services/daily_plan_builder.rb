# その日の「配置から時間割まで」を1回で作る(ROADMAP 2-14。班長の毎朝を「出勤を付けて、ボタンを1回押す」にする)。
#
# 1. 自動配置(allocate。以前の［自動で配置する］〈RotationsController#create。2026-11-26 に画面から外した〉と同じ処理)
#    出勤者を配置場所へ割り振り(StaffAllocator)、休憩の偏りを縮める当てはめ(RestForecast.balance)をして、
#    その日の WorkDay に保存する。待機の人を手動で班に決めた分は白紙に戻す
# 2. 班ごとの時間割(RotationScheduleGenerator.call_grouped_by_code。［時間割を作る］と同じ)。
#
# 止める条件は、今の画面と同じ(抜け道を作らない):
# - 出勤が上限を超えた日(AttendanceLimit#exceeded?。無料・個人のプラン)は、配置も時間割も作らない
# - その日の配置場所か出勤者が無ければ、配置しない
# 基本の配置場所(Post#base_post)は、その日の必要の一覧を読むときに入る(PostActivation の先頭)。
# 前の日に翌日の分を作るときは、date に翌日を渡す(画面では Current.work_date を翌日に切り替えて押す)。
class DailyPlanBuilder
  # status:
  #   :created        配置して、すべての班の時間割を作った
  #   :partly_failed  配置したが、時間割を作れなかった班がある(failed_groups)
  #   :allocated      配置だけした(allocate のとき)
  #   :limit_exceeded 出勤の上限を超えていて止めた(message に案内。画面は PlanGuide の attendance も出す)
  #   :missing        配置場所か出勤者が無くて止めた(missing に :posts・:staffs。登録が無いのか、その日に選んでいないのかは
  #                   posts_registered・staffs_registered)
  # balanced: 休憩の偏りを縮めるために待機へ回した提案(RestForecast::Suggestion)の一覧
  # shortage: 必要人数の合計に出勤者が足りないとき { required:, attending:, short: }(足りていれば nil)
  # groups: 時間割を作った班(RotationGroup)。failed_groups: そのうち作れなかった班
  Result = Struct.new(:status, :message, :policy, :balanced, :shortage, :missing, :posts_registered, :staffs_registered,
                      :groups, :failed_groups, keyword_init: true) do
    def success? = status.in?(%i[created allocated])
    def stopped? = status.in?(%i[limit_exceeded missing])
  end

  # policy: 自動配置の方針(StaffAllocator::POLICIES)。省略したら、その日に最後に選んだ方針(画面の既定と同じ)
  def initialize(date: Current.work_date, policy: nil)
    @date = date
    @policy = StaffAllocator.normalize_policy(policy.presence || WorkDay.for(date).policy)
  end

  # 配置から時間割まで作る。
  # 配置と時間割は1つのトランザクションで書く。途中で例外が出たら、配置も時間割も押す前に戻る
  # (時間割の作成の中は、データベースへの書き込みだけ。メール・ジョブなど外への知らせは無い。
  # 班をまたぐ休憩回しの作り直しは requires_new で、その中だけ戻せる)。
  # 一部の班の時間割が作れなかった(:partly_failed。例外ではなく false が返る)ときは、［時間割を作る］と同じく
  # 作れた班と配置は残す
  def call
    ActiveRecord::Base.transaction do
      allocation = allocate(limit_action: "作成")
      next allocation if allocation.stopped?

      work_day = WorkDay.for(@date)
      # 配置からやり直すので、その日の時間割のマスの変更は持ち越さない(ScheduleOverride の先頭)
      results = RotationScheduleGenerator.call_grouped_by_code(date: @date, assignments: work_day.assignments,
                                                               standby: work_day.standby_groups, clear_changes: true)
      # 今の配置で作り直したので、「時間割が前の配置のまま」の印は消す(WorkDay の先頭)
      work_day.update!(schedule_outdated: false)
      groups = results.map { |r| r[:group] }
      failed = results.reject { |r| r[:success] }.map { |r| r[:group] }.compact
      allocation.status = failed.empty? ? :created : :partly_failed
      allocation.groups = groups
      allocation.failed_groups = failed
      allocation
    end
  end

  # 自動配置だけする(limit_action: 上限の案内の「〜してください」の言葉)。画面からは call の中でだけ使う
  def allocate(limit_action: "実行")
    limit = AttendanceLimit.new(@date)
    return Result.new(status: :limit_exceeded, message: limit.exceeded_message(limit_action), policy: @policy) if limit.exceeded?

    # 何度押しても同じ結果になるよう、登録の順(ID)で渡す(StaffAllocator・RestForecast.balance とも)
    staffs = Staff.attending_on(@date).order(:id).to_a
    posts = Post.active_on(@date).order(:id).to_a
    if posts.empty? || staffs.empty?
      return Result.new(status: :missing, policy: @policy, missing: [ (:posts if posts.empty?), (:staffs if staffs.empty?) ].compact,
                        posts_registered: Post.exists?, staffs_registered: Staff.in_current_site.exists?)
    end

    result = StaffAllocator.new(posts:, staffs:, policy: @policy, date: @date).call

    # 休憩の偏りを縮める提案(RestForecast#suggestion)が出なくなるまで、その移し方を当てはめておく
    # (自動配置の直後には提案が出ない。手動で動かして偏ったときだけ提案が出る)
    # 自動配置をやり直したら、待機の人を手で班に決めた分も白紙に戻す
    assignments, unassigned_ids, standby, balanced, filled = RestForecast.balance(posts, staffs, result.assignments,
                                                                                  unassigned: result.unassigned.map(&:id), date: @date)
    notes = result.notes.deep_dup
    balanced.each { |suggestion| notes.each_value { |n| n["reasons"]&.delete(suggestion.staff.id.to_s) } }
    # 待機へ回した人の代わりに、同じ班の待機から配置場所へ入れた人
    filled.each do |post_id, staff_id|
      (notes[post_id] ||= { "reasons" => {}, "warnings" => [] })["reasons"] ||= {}
      notes[post_id]["reasons"][staff_id.to_s] = [ "休憩の偏りを縮めるため、待機から入れました" ]
    end

    WorkDay.for(@date).update!(assignments:, unassigned_staff_ids: unassigned_ids,
                               policy: @policy, assignment_notes: notes, standby_groups: standby)

    Result.new(status: :allocated, policy: @policy, balanced:, shortage: self.class.staff_shortage(posts, staffs.size),
               groups: [], failed_groups: [])
  end

  # 同時に要る人数と出勤者の数。出勤者が少なければ { required:, attending:, short: } を返す(足りていれば nil)。
  # 必要な時間のある配置場所は、その時間だけ数える(Post.peak_need。いちばん多く要る時刻の人数。
  # 一日中の配置場所だけなら、今までどおり必要人数の合計)
  def self.staff_shortage(posts, attending)
    required = Post.peak_need(posts)
    return nil if posts.empty? || attending.zero? || attending >= required

    { required:, attending:, short: required - attending }
  end
end
