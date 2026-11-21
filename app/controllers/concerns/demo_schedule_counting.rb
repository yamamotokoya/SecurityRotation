# 見本(DemoSite の先頭)で初めて時間割を作ったら、/numbers の「見本で時間割を作った」に1人足す。
# 時間割を作る操作(［時間割を作る］・［配置から時間割まで作る］)の前後に付ける
module DemoScheduleCounting
  extend ActiveSupport::Concern

  class_methods do
    def count_demo_first_schedule_on(only:)
      before_action :remember_demo_without_schedule, only: only
      after_action :count_demo_first_schedule, only: only
    end
  end

  private

  # 見本には過去の日の時間割(経験の元)が入っているので、時間割を作ったかは、時間割の作成の記録
  # (ScheduleChangeLog。Funnel の「使い始めた」と同じ見分け方)で見る。作れたかは、その日のコマで見る
  def remember_demo_without_schedule
    @demo_without_schedule = demo_organization.present? &&
      !ScheduleChangeLog.where("summary LIKE ?", Funnel::SCHEDULE_CREATED_SUMMARY).exists?
  end

  def count_demo_first_schedule
    DemoSite.count!("demo_schedule") if @demo_without_schedule && ScheduleSlot.where(work_date: Current.work_date).exists?
  end
end
