module RecordsHelper
  # 変更の記録(ScheduleChangeLog)のうち、時間割を作ったときの分(作成・一括作成)。全部のコマが並んで
  # 手動の入れ替えが埋もれるので、1行に畳む(開けば中身が見える)。見分け方は数字の画面(Funnel::SCHEDULE_CREATED_SUMMARY)と同じ
  def schedule_creation_log?(log) = log.summary.include?("時間割の") && log.summary.include?("作成")

  # 作成の記録の変わったコマの数(書き切れなかった分も入れる)
  def schedule_change_count(log) = log.details.size + log.details_omitted.to_i

  # 「誰が」。ユーザーには名前の欄が無いので、操作した人のメールアドレス。分からないときは「不明」(記録は必ずログインした人の操作で残るため、「自動」とは書かない)
  def schedule_changer_label(log)
    return log.user_email if log.user_email.present?

    "不明"
  end

  # 記録になる予定の時刻。その日のうちなら「18:30」、翌日なら「翌日 6:00」
  def recordable_time_label(time, date)
    clock = time.strftime("%-H:%M")
    case (time.to_date - date).to_i
    when 0 then clock
    when 1 then "翌日 #{clock}"
    else "#{japanese_date_label(time.to_date)} #{clock}"
    end
  end

  # 例: 鈴木 一郎（S001）。社員番号が無ければ名前だけ。
  # 配置場所などを消す前に先に残した分(先取り)は、時間割から消えた時刻を添える
  def record_person(entry)
    name = entry.staff_name.presence || "（名前なし）"
    label = entry.employee_number.present? ? "#{name}（#{entry.employee_number}）" : name
    entry.early? && entry.created_at ? "#{label}［#{entry.created_at.strftime('%-m/%-d %-H:%M')}に時間割から削除］" : label
  end

  def record_people(entries) = entries.map { |e| record_person(e) }.join("、")

  # 「記録」の画面のタブ(2026-11-26 に、書く場所が3つあったのを「記録」1つにまとめた)。
  # 時間割の記録・その日のメモ(RecordsController)・トラブル報告(TroubleReportsController)・
  # スタッフからの報告(StaffReportsController)を、同じタブで行き来する。見られる人の決まりは、それぞれの画面のまま。
  # 未確認の数は、スタッフからの報告(今の現場)と、トラブル報告(法人の機能が使える会社だけ。見られる分)に出す
  RecordTab = Struct.new(:key, :label, :path, :count, keyword_init: true)

  def record_tabs(date: nil)
    organization = Current.user.organization
    trouble_count = (TroubleReport.visible_to(Current.user).unchecked.count if organization.trouble_reports?)
    [
      RecordTab.new(key: :schedule, label: "時間割の記録", path: records_path(date:)),
      RecordTab.new(key: :notes, label: "その日のメモ", path: records_path(tab: "notes", date:)),
      RecordTab.new(key: :trouble, label: "トラブル報告", path: trouble_reports_path, count: trouble_count),
      RecordTab.new(key: :staff, label: "スタッフからの報告", path: staff_reports_path, count: StaffReport.unchecked.count)
    ]
  end
end
