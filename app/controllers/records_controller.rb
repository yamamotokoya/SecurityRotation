# 時間割の記録の画面(管理者・現場の責任者。今の現場=担当の現場の分だけ)。
# 取引先からクレームが来たときに、日付 → 配置場所 → 時間で絞り込んで
# 「その時間その場所にいた人」と、その前後の交代・休憩を調べる。
# 日付だけなら、その日の全体(配置場所ごと)・変更の記録・メモを出す。印刷できる。
# 見られる期間はプランで決まる(Organization#record_view_days)。決まりは ScheduleRecordDay の先頭
class RecordsController < ApplicationController
  def show
    @organization = Current.user.organization
    @today = Date.current
    @date = parse_date(params[:date]) || @today - 1
    @date = @today if @date > @today
    @viewable_since = @organization.record_viewable_since(@today)
    @viewable = @organization.record_viewable?(@date, @today)
    # CSV の書き出しの期間(既定は今月の1日〜今日。エラーで戻ったときは入れた期間のまま)
    @export_from = parse_date(params[:export_from]) || @today.beginning_of_month
    @export_to = parse_date(params[:export_to]) || @today
    return unless @viewable

    @record_day = ScheduleRecordDay.find_by(work_date: @date)
    entries =
      if @record_day
        @record_day.schedule_records.to_a
      else
        @recordable_at = ScheduleRecorder.new(Current.site).recordable_at(@date)
        # 今の時間割に、消す前に先に残した分(先取り)を足して見せる
        ScheduleSlot.where(work_date: @date).includes(:staff, :post, :rotation_group)
                    .map { |slot| ScheduleRecord.new(ScheduleRecord.attributes_from(slot)) } +
          ScheduleRecord.where(work_date: @date).early_unattached.to_a
      end
    @book = ScheduleRecordBook.new(entries)
    @post_name = params[:post].presence if @book.post_names.include?(params[:post])
    @time = params[:time].to_s[/\A\d{2}:\d{2}/]
    @change_logs = ScheduleChangeLog.where(work_date: @date).order(:created_at)
    @notes = DayNote.where(work_date: @date).order(:created_at)
  end

  private

  def parse_date(value)
    Date.iso8601(value.to_s) if value.present?
  rescue ArgumentError # Date::Error も、長すぎる文字列の ArgumentError もまとめて受ける
    nil
  end
end
