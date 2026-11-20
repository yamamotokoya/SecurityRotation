# 「記録」の画面の「CSV で書き出す」(今の現場の分だけ)。
# 法人・complimentary・お試し中だけ使える(Organization#csv_export?)。お試しのあとの個人プランは URL を直接開いても
# 書き出さず、記録の画面へ案内つきで戻す。中身の決まりは RecordCsv の先頭
class RecordExportsController < ApplicationController
  KINDS = { "schedule" => "時間割", "attendance" => "出勤" }.freeze

  def show
    unless Current.user.organization.csv_export?
      return redirect_to records_path, alert: "CSV の書き出しは法人プランで使えます。記録はこの画面で今まで通り見られます。", flash: { plan_guide: "csv" }
    end

    kind = params[:kind].to_s
    return back_with("書き出すものを選んでください。") unless KINDS.key?(kind)

    from = parse_date(params[:from])
    to = parse_date(params[:to])
    error = period_error(from, to)
    return back_with(error) if error

    csv = RecordCsv.new(Current.site, from, to).public_send(kind)
    send_data csv, type: "text/csv; charset=utf-8", filename: file_name(kind, from, to)
  end

  private

  def period_error(from, to)
    today = Date.current
    if from.nil? || to.nil? then "期間の開始日と終了日を入れてください。"
    elsif to < from then "終了日は開始日と同じ日か、そのあとの日にしてください。"
    elsif to > today then "終了日は今日（#{today.month}月#{today.day}日）までにしてください。"
    elsif (to - from).to_i + 1 > Organization::CSV_EXPORT_MAX_DAYS
      "期間は1年（#{Organization::CSV_EXPORT_MAX_DAYS}日）までにしてください。"
    end
  end

  # 入れた期間を残したまま、記録の画面へ戻す
  def back_with(message)
    redirect_to records_path(export_from: params[:from].presence, export_to: params[:to].presence), alert: message
  end

  # 例: rotepon_時間割_上野動物園_20261101-20261112.csv(ファイル名に使えない文字は _ にする)
  def file_name(kind, from, to)
    site_name = Current.site.name.to_s.gsub(/[\\\/:*?"<>|[:space:]]+/, "_")
    "rotepon_#{KINDS[kind]}_#{site_name}_#{from.strftime('%Y%m%d')}-#{to.strftime('%Y%m%d')}.csv"
  end

  def parse_date(value)
    Date.iso8601(value.to_s) if value.present?
  rescue ArgumentError # Date::Error も、長すぎる文字列の ArgumentError もまとめて受ける
    nil
  end
end
