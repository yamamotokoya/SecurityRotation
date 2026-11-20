# 「休憩が少なめの人」(RestHistoriesController)の数字の書き方
module RestHistoriesHelper
  # 使えるプランの案内(一覧の上に小さく出す)。今は全部のプランで使える(期間限定)。
  # 有料プランだけにするときは、ここと ApplicationController#rest_history_available? を直す。
  # 日付や切り替えの条件は画面に出さない
  AVAILABILITY_NOTE = "今は全部のプランで使えます（期間限定）".freeze

  def rest_history_availability_note = AVAILABILITY_NOTE

  # 分の書き方(整数。35 → "35分")
  def rest_minutes_text(minutes) = "#{minutes.round}分"

  # その日の見込みとの差(マイナスは少ない)。"−12分"・"＋5分"・"±0分"
  def rest_difference_text(minutes)
    value = minutes.round
    return "±0分" if value.zero?

    "#{value.negative? ? '−' : '＋'}#{value.abs}分"
  end
end
