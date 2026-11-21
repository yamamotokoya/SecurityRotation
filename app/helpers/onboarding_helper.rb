module OnboardingHelper
  # 各画面の上部に出す「この画面でやること」(あとで業界ごとの用語辞書へ
  # 移しやすいよう、文言はここにまとめておく)
  PAGE_HINTS = {
    posts: "人を配置する場所（持ち場）と必要人数を登録します。毎日使う配置場所は、編集で「基本の配置場所に設定する」にチェックを付けると、自動でその日の「必要な配置場所」に設定されます。いくつかの配置場所を同じ人たちで順番に回すときは「ローテーション」でまとめます。",
    staffs: "現場のスタッフを登録します。エクセルからの貼り付けや CSV で、まとめて登録することもできます。評価や資格は［編集］で決めます。",
    attendance: "%{day}来る人のスイッチを押して「出勤」にします。チェックを付けて、まとめて出勤にもできます。付け終わったら、下の［配置から時間割まで作る］を押します。",
    board: "表で1日の流れを確かめます。配置を変えたり担当を入れ替えたりするときは、［編集する］を押してマスを押します。できあがったら共有リンクを作り、スタッフに送りましょう。",
    board_shared: "表で1日の流れを確かめます。配置を変えたり担当を入れ替えたりするときは、［編集する］を押してマスを押します。共有リンクはできています。LINEなどでスタッフに送ってください。",
    day_templates: "「平日」「イベント日」のような組み合わせを、配置場所の画面の「ひな形・ほかの日からコピー」で保存し、当てはめます。",
    qualifications: "資格は、スタッフの持つ資格と、配置場所に要る有資格者の人数に使います。登録したら、スタッフの編集画面で持っている資格を、配置場所の編集画面で必要な人数を設定します。"
  }.freeze

  # チェックリストを表示している間(＝使い方に慣れるまで)だけ出す
  def show_onboarding?
    Current.user.present? && Current.user.onboarding_dismissed_at.nil?
  end

  def onboarding_checklist
    @onboarding_checklist ||= OnboardingChecklist.new(day_word: work_day_word)
  end

  def onboarding_hint(page)
    return unless show_onboarding?

    tag.div(class: "onboarding-hint") do
      safe_join([ tag.strong("この画面でやること："), format(PAGE_HINTS.fetch(page), day: work_day_word) ], " ")
    end
  end
end
