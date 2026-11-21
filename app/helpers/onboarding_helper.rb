module OnboardingHelper
  # 各画面の上部に出す「この画面でやること」(あとで業界ごとの用語辞書へ
  # 移しやすいよう、文言はここにまとめておく)
  PAGE_HINTS = {
    posts: "人を配置する場所（持ち場）を登録し、%{day}使うものを「必要」にします。毎日使う配置場所は「基本の配置場所」にしておくと、自動でその日の「必要な配置場所」に設定されます。よく使う組み合わせは、上の欄でひな形に保存できます。いくつかの配置場所を順番に回すときは「班」で組み合わせます。",
    staffs: "スタッフを登録し、%{day}出勤する人の「休み」を押して「出勤」にします。チェックを付けて、まとめて出勤にもできます。CSV でまとめて取り込むこともできます。",
    board: "表で1日の流れを確かめます。配置を変えたり担当を入れ替えたりするときは、［編集する］を押してマスを押します。できあがったら共有リンクを作り、スタッフに送りましょう。",
    board_shared: "表で1日の流れを確かめます。配置を変えたり担当を入れ替えたりするときは、［編集する］を押してマスを押します。共有リンクはできています。LINEなどでスタッフに送ってください。",
    day_templates: "「平日」「イベント日」のような組み合わせを、配置場所の画面の上の欄で保存し、当てはめます。",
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
