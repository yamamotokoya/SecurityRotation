# トラブル報告の画面で使う部品(TroubleReport の先頭)
module TroubleReportsHelper
  # 区分の札。色だけに頼らず、いつも文字で出す
  def trouble_category_tag(report)
    tag.span(report.category_label, class: [ "trouble-tag", "trouble-tag-#{report.category}" ])
  end

  # 例: 11月12日(木) 14:05(今年でなければ年も付ける)
  def trouble_time_label(time)
    time = time.in_time_zone
    date = japanese_date_label(time.to_date)
    date = "#{time.year}年#{date}" unless time.year == Time.current.year
    "#{date} #{time.strftime('%H:%M')}"
  end

  # 開いている画面に「新しくして」の合図を受け取る(配るのは合図だけ。TroubleReportsChannel が権限を確かめる)
  # 一覧: 管理者は会社の分、現場の責任者は使える現場ごとの分。1件の画面: その報告の現場の分
  def trouble_report_streams(report: nil)
    streams =
      if report then [ TroubleReport.stream_for_site(report.site) ]
      elsif Current.user.admin? then [ TroubleReport.stream_for_organization(Current.user.organization) ]
      else Current.user.accessible_sites.order(:id).map { |site| TroubleReport.stream_for_site(site) }
      end
    safe_join(streams.map { |streamables| turbo_stream_from(*streamables, channel: TroubleReportsChannel) })
  end
end
