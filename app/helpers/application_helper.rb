module ApplicationHelper
  JAPANESE_WEEKDAYS = %w[日 月 火 水 木 金 土].freeze

  # 例: 9月1日(火)
  def japanese_date_label(date)
    "#{date.month}月#{date.day}日(#{JAPANESE_WEEKDAYS[date.wday]})"
  end

  # ★ 追加: 編集中の日付を、画面の文言に埋め込む呼び方にする。
  # 今日なら「本日」、明日・昨日はそのまま、それ以外は「9月1日(火)」。
  # (以前は画面の文言が「本日」固定だったが、前日に翌日分を準備できるように
  # したため、実際に編集している日付が分かる表記にする)
  def work_day_word(date = Current.work_date)
    case (date - Date.current).to_i
    when 0  then "本日"
    when 1  then "明日"
    when -1 then "昨日"
    else japanese_date_label(date)
    end
  end

  # 現場のルールを最後に変えた日(「11月12日」。今年でなければ「2025年11月12日」)。
  # 揉めごとのときに「いつ変わったか」が分かるよう、スタッフ向けの画面にも出す
  def rules_updated_label(site)
    time = site.rules_updated_at&.in_time_zone
    return unless time

    time.year == Time.current.year ? "#{time.month}月#{time.day}日" : "#{time.year}年#{time.month}月#{time.day}日"
  end

  # 絵文字の代わりに使う、細い線の印(24x24 の線画。色は文字の色に合わせる)。
  # 飾りなので読み上げない(意味は横の文字で伝える)
  ICON_PATHS = {
    check: "M5 12.5l4.5 4.5L19 7.5",
    minus: "M7 12h10",
    alert: "M12 4.5l8.5 15h-17z M12 10v4.5 M12 17.2v.1",
    info: "M12 3.5a8.5 8.5 0 1 0 0 17 8.5 8.5 0 0 0 0-17z M12 11v5 M12 8v.1",
    chevron_left: "M14.5 6l-6 6 6 6",
    chevron_right: "M9.5 6l6 6-6 6",
    arrow_left: "M19 12H5 M11 6l-6 6 6 6",
    arrow_right: "M5 12h14 M13 6l6 6-6 6",
    print: "M7 9V4h10v5 M7 17H5a1 1 0 0 1-1-1v-5a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v5a1 1 0 0 1-1 1h-2 M7 14h10v6H7z",
    link: "M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1 M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1",
    grip: "M9 6.5v.1 M9 12v.1 M9 17.5v.1 M15 6.5v.1 M15 12v.1 M15 17.5v.1",
    plus: "M12 5v14 M5 12h14",
    pencil: "M4 20h4L19 9l-4-4L4 16z M13.5 6.5l4 4",
    menu: "M4 7h16 M4 12h16 M4 17h16",
    clipboard: "M9 4h6v3H9z M9 5.5H6.5a1 1 0 0 0-1 1V20a1 1 0 0 0 1 1h11a1 1 0 0 0 1-1V6.5a1 1 0 0 0-1-1H15 M9 11.5h6 M9 15.5h4",
    camera: "M4 8h3l2-2.5h6L17 8h3a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V9a1 1 0 0 1 1-1z M12 10.5a3.5 3.5 0 1 0 0 7 3.5 3.5 0 0 0 0-7z",
    message: "M5 5h14a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1h-7.5L7 19.5V16H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z M8 9.5h8 M8 12.5h5",
    download: "M12 4v11 M7.5 10.5L12 15l4.5-4.5 M5 19.5h14",
    # ドクロ(配置場所の負担度の印。PostsHelper#burden_skulls)
    skull: "M12 3a7.5 7.5 0 0 0-7.5 7.5c0 2.4 1.1 4.3 3 5.5V19a1 1 0 0 0 1 1h7a1 1 0 0 0 1-1v-3c1.9-1.2 3-3.1 3-5.5A7.5 7.5 0 0 0 12 3z " \
           "M9 9.8a1.6 1.6 0 1 0 0 3.2 1.6 1.6 0 0 0 0-3.2z M15 9.8a1.6 1.6 0 1 0 0 3.2 1.6 1.6 0 0 0 0-3.2z " \
           "M12 14l-.9 1.6h1.8z M10.5 20v-2.2 M13.5 20v-2.2",
    # 消す(勤務の行の削除など)
    close: "M6 6l12 12 M18 6L6 18"
  }.freeze

  def icon(name, small: false)
    tag.svg(class: [ "icon", ("icon-sm" if small) ], viewBox: "0 0 24 24", fill: "none", stroke: "currentColor",
            "stroke-width": name == :grip ? 3 : 1.8, "stroke-linecap": "round", "stroke-linejoin": "round",
            "aria-hidden": "true", focusable: "false") do
      tag.path(d: ICON_PATHS.fetch(name))
    end
  end

  # 上の帯のメニューで、今いる画面の項目を光らせるための区分。
  # 毎日使う画面(出勤登録・配置場所など)と、最初に決める画面(設定▾の中。SETTINGS_SECTIONS)を分ける
  def nav_section
    case controller_name
    when "rotations", "ng_pairs" then :rotation
    when "site_rules" then :board # 現場のルールは時間割の画面(共有リンクのカード)からたどる
    when "rest_histories" then :board # 休憩が少なめの人も、時間割の画面のボタンから開く
    when "rotation_groups" then %w[board show].include?(action_name) ? :board : :groups
    # 出勤の切り替えは出勤登録の画面。登録・編集・名簿の取り込みは設定の中
    when "staffs" then action_name == "index" ? :attendance : :staff_manage
    when "posts" then action_name == "index" ? :posts : :post_manage
    when "organizations" then :organization
    when "site_shifts" then :shifts # 勤務の分け方(設定▾の中。会社の設定の現場の行からも開く)
    when "billing" then :billing
    when "funnels" then :funnel
    # 「記録」の画面のタブ(時間割の記録・その日のメモ・トラブル報告・スタッフからの報告。RecordsHelper#record_tabs)
    when "records", "day_notes", "trouble_reports", "trouble_report_comments", "staff_reports" then :records
    when "help" then :help
    end
  end

  # 設定▾の中の画面(開いているときは「設定」を今いる印にする)
  SETTINGS_SECTIONS = %i[staff_manage post_manage groups shifts organization billing].freeze

  # 上の帯に日付(前の日・次の日・日付選び)を出す画面。日付で中身が変わる毎日の画面だけ
  # (出勤登録・配置場所・配置・時間割・記録)。スタッフの登録・資格・ローテーションの登録・会社の設定などは
  # 日付と関係ないので出さない(現場の切り替えは出す)。NGペア・現場のルールも日付と関係ない
  DATED_SECTIONS = %i[attendance posts rotation board records].freeze
  UNDATED_CONTROLLERS = %w[ng_pairs site_rules].freeze

  def work_date_bar? = DATED_SECTIONS.include?(nav_section) && UNDATED_CONTROLLERS.exclude?(controller_name)

  def nav_link(label, path, section)
    active = nav_section == section
    link_to label, path, class: [ "nav-link", ("nav-link-active" if active) ], aria: { current: (active ? "page" : nil) }
  end

  def nav_settings_active? = SETTINGS_SECTIONS.include?(nav_section)

  # 設定▾の中の1項目
  def nav_settings_link(label, path, section)
    active = nav_section == section
    link_to label, path, class: [ "nav-settings-item", ("is-current" if active) ], aria: { current: (active ? "page" : nil) }
  end

  # お客さん向けの問い合わせ先のメールアドレス(config/application.rb)
  def support_email
    Rails.application.config.x.support_email
  end

  # 「戻る」「キャンセル」のリンク先。return_to はこのアプリの中のパス(/ で始まるもの)だけ使い、
  # それ以外(外のサイト・javascript: など)のときは fallback に戻す
  def safe_return_path(fallback)
    # 保存後の戻り先(コントローラの url_from)と同じ判定にそろえる。タブや改行を混ぜた値も通さない
    controller.url_from(params[:return_to].to_s) || fallback
  end
end
