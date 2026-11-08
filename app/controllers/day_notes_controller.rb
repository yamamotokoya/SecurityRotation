# その日のメモを書き足す(時間割の画面・記録の画面から)。今の現場の分だけ。
# 書いたメモは直したり消したりしない(DayNote の先頭)
class DayNotesController < ApplicationController
  def create
    note = DayNote.new(day_note_params.merge(user_id: Current.user.id, user_email: Current.user.email_address))
    back = url_from(params[:return_to]) || records_path(date: note.work_date)

    if note.work_date && !Current.user.organization.record_viewable?(note.work_date)
      redirect_to back, alert: "この日は今のプランで見られる期間の外なので、メモを書けません。"
    elsif note.save
      redirect_to back, notice: "#{helpers.japanese_date_label(note.work_date)}のメモを残しました。"
    else
      redirect_to back, alert: "メモを残せませんでした: #{note.errors.full_messages.join('、')}"
    end
  end

  private

  def day_note_params
    params.require(:day_note).permit(:work_date, :body)
  end
end
