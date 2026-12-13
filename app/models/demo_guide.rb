# 見本(DemoSite の先頭)の上に出す「見本の手順」。済んだかどうかは、登録済みのデータから毎回計算する
# (OnboardingChecklist と同じ考え方。チェック状態を別に保存しない)。今の現場・編集中の日付で見る
class DemoGuide
  Step = Struct.new(:key, :title, :description, :done, :path, keyword_init: true) do
    alias_method :done?, :done
  end

  attr_reader :date, :work_day

  def initialize(date: Current.work_date, work_day: Current.work_day)
    @date = date
    @work_day = work_day
  end

  # path は Rails のルートの名前と、ページの中の行き先(anchor)
  def steps
    @steps ||= [
      Step.new(key: :attendance, title: "出勤を選ぶ",
        description: "出勤登録の画面で、休みの「#{DemoSite.first_off_staff_name}」さんを出勤にしてみます（そのままでも次へ進めます）",
        done: attendance_changed? || assigned?, path: [ :staffs_path ]),
      Step.new(key: :schedule, title: "配置から時間割まで作る",
        description: "「配置から時間割まで作る」を押すと、評価・資格・NGペアを見て配置し、交代と休憩の時間割まで作ります。配置の画面のカードで、その人を選んだ理由も見られます",
        done: schedule_exists?, path: [ :rotation_path, { anchor: "step3" } ]),
      Step.new(key: :share, title: "スタッフのスマホで見る",
        description: "時間割の画面で「共有リンクを作る」を押し、スタッフに届く画面を開いてみます",
        done: schedule_exists? && day_share_token.present?, path: [ :board_rotation_groups_path ])
    ]
  end

  def done_count = steps.count(&:done?)
  def total = steps.size
  def complete? = done_count == total
  def next_step = steps.find { |step| !step.done? }
  def share_token = (day_share_token if schedule_exists?)

  private

  def assigned? = work_day.assignments.present?

  # 共有リンクは日の行に持つ(勤務を分けた現場でも1日1つ。WorkDay の先頭)
  def day_share_token = WorkDay.find_day_row(date)&.share_token

  def attendance_changed?
    Staff.attending_on(date).count != DemoSite.initial_attending_count
  end

  def schedule_exists?
    return @schedule_exists if defined?(@schedule_exists)

    @schedule_exists = ScheduleSlot.where(work_date: date).exists?
  end
end
