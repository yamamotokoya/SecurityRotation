module PlanGuideHelper
  # 上限の案内(PlanGuide)を出す。個人プランでなければ何も出さない(PlanGuide の先頭)。
  # in_flash: フラッシュの下に出すとき(実際に止められたとき)。layouts/application から呼ぶ。
  #
  # ボタンの組は1画面に1つだけ:
  # - フラッシュの案内があれば、同じ場面の画面の中の案内は出さず、ほかの場面は文だけ(ボタンはフラッシュの案内に付く)
  # - フラッシュが無ければ、最初に出した画面の中の案内だけにボタンを付ける
  # (画面の中身はレイアウトより先に描かれるので、フラッシュの有無は flash[:plan_guide] で先に見る)
  # 出したら回数を数える(ブラウザの先読み・ロボットは数えない。DailyPageVisit.countable?)
  def plan_guide(kind, in_flash: false)
    guide = PlanGuide.for(kind, Current.user&.organization)
    return unless guide

    if in_flash
      actions = true
    else
      flash_kind = PlanGuide.for(flash[:plan_guide], guide.organization)&.kind
      return if flash_kind == guide.kind

      actions = flash_kind.nil? && !@plan_guide_actions_shown
      @plan_guide_actions_shown = true if actions
    end

    guide.count!(view: !in_flash) if DailyPageVisit.countable?(request)
    render "shared/plan_guide", guide:, in_flash:, actions:
  end
end
