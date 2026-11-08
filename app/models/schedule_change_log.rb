# 時間割に手動で入れた変更の記録(誰が・いつ・何を・どう変えた)。
# 時間割の作成・作り直し、名札の入れ替え、例外配置、交代時間の変更など、時間割のコマを
# 変える操作のたびに、操作の前後のコマを比べて残す(ScheduleChangeRecording)。
# 変えた人のメールアドレスは文字で持つので、ユーザーを消しても残る。
#
# details の例: ["10:00〜10:30 正面ゲート: 鈴木 → 田中"]
# 作り直しで変わったコマが多いときは DETAILS_LIMIT 件までにして、残りは件数だけ持つ
class ScheduleChangeLog < ApplicationRecord
  include SiteScoped

  DETAILS_LIMIT = 100

  validates :work_date, :summary, presence: true

  def readonly? = persisted? || super

  # 操作の前後のスナップショット(ScheduleSnapshot.capture)を比べて残す。
  # 変わったコマが無ければ残さない(always: true の操作=時間割の作成・作り直しは、変わらなくても残す)
  def self.record!(date:, summary:, before:, after:, user:, always: false)
    lines = ScheduleSnapshot.diff(before, after)
    return if lines.empty? && !always

    create!(work_date: date, summary:, user_id: user&.id, user_email: user&.email_address,
            details: lines.first(DETAILS_LIMIT), details_omitted: [ lines.size - DETAILS_LIMIT, 0 ].max)
  end

  def changer = user_email.presence || "不明"

  # 人が読む説明文。例「10:00〜10:30 正面ゲート: 鈴木 → 田中（yamada@example.com が変更）」
  def descriptions
    details.map { |line| "#{line}（#{changer} が変更）" }
  end
end
