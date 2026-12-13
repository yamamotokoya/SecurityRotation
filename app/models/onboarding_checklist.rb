# はじめて使う人向けの「はじめにやること」。各項目が済んでいるかは、
# 登録済みのデータから毎回計算する(チェック状態を別に保存しない)。
# 3番目以降は、編集中の日付ごとの進み具合になる。
class OnboardingChecklist
  Item = Struct.new(:key, :title, :description, :done, :path_name, :anchor, keyword_init: true) do
    alias_method :done?, :done
  end

  attr_reader :date, :work_day, :day_word

  # day_word: 画面の表記に合わせた日付の呼び方(「本日」「明日」など。
  # ApplicationHelper#work_day_word の結果を渡す)
  def initialize(date: Current.work_date, work_day: Current.work_day, day_word: "本日")
    @date = date
    @work_day = work_day
    @day_word = day_word
  end

  def items
    @items ||= [
      item(:posts, "配置場所を登録する", "人を配置する場所（持ち場）と、必要な人数・交代のしかたを登録します。毎日使う配置場所は「基本の配置場所に設定する」にチェックを付けます",
        Post.exists?, :manage_posts_path),
      item(:staffs, "スタッフを登録する", "1人ずつ登録するほか、エクセルからの貼り付けや CSV でまとめて登録できます",
        Staff.in_current_site.exists?, :manage_staffs_path),
      item(:activations, "#{day_word}必要な配置場所を選ぶ", "配置場所の画面のスイッチで、#{day_word}使う場所を「必要」にします（基本の配置場所は、自動で「必要な配置場所」に設定されます）",
        Post.active_on(date).exists?, :posts_path),
      item(:attendance, "#{day_word}出勤するスタッフを選ぶ", "出勤登録の画面で、#{day_word}出勤する人を「出勤」にします",
        Staff.attending_on(date).exists?, :staffs_path),
      # 以前は「自動配置を実行する」「時間割を作る」の2つだった。毎朝の操作を1つのボタンにまとめたので、1項目にした(2026-11-26)
      item(:schedule, "配置から時間割まで作る", "配置の画面で「配置から時間割まで作る」を押すと、出勤の人を配置場所に割り振り、時間割まで作ります。配置は、あとから配置の画面で確かめて直せます",
        schedule_exists?, :rotation_path, anchor: "step3"),
      # 時間割が無いのにリンクだけ発行済み(サンプルを消した後など)は済にしない
      item(:share, "スタッフに共有リンクを送る", "時間割の画面で共有リンクを発行し、LINEなどでスタッフに送ります",
        schedule_exists? && share_token.present?, :board_rotation_groups_path)
    ]
  end

  def done_count = items.count(&:done?)
  def total = items.size
  def complete? = done_count == total

  # 次にやる項目(全部済んでいれば nil)
  def next_item = items.find { |i| !i.done? }

  private

  # 共有リンクは日の行に持つ(勤務を分けた現場でも1日1つ。WorkDay の先頭)
  def share_token = WorkDay.find_day_row(date)&.share_token

  def schedule_exists?
    return @schedule_exists if defined?(@schedule_exists)

    @schedule_exists = ScheduleSlot.where(work_date: date).exists?
  end

  # anchor: 配置の画面の中の行き先(チェックリストと同じ画面なので、ページ内を移動する)
  def item(key, title, description, done, path_name, anchor: nil)
    Item.new(key:, title:, description:, done: done ? true : false, path_name:, anchor:)
  end
end
