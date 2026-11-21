class ScheduleSlotsController < ApplicationController
  include ScheduleChangeRecording
  before_action :set_schedule_slot, only: %i[update swap]
  record_schedule_changes(only: :update) { "コマの担当の変更" }
  record_schedule_changes(only: :swap) { "名札の入れ替え" }

  # テキスト入力等での単体更新用
  def update
    if @schedule_slot.update(schedule_slot_params)
      render json: { status: "success", slot: @schedule_slot }
    else
      render json: { status: "error", errors: @schedule_slot.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # ドラッグ＆ドロップによる2枠間の入れ替え・移動用
  # 枠（配置場所・時間帯・種別）はそのままに、担当するスタッフ（staff_id）だけを入れ替える。
  # 別のグループのコマとも、時間帯がまったく同じなら入れ替えられる
  # （例: 10:00-10:30 の正門の山本 ↔ 駐車場の鈴木）
  def swap
    target_slot = ScheduleSlot.find(params[:target_slot_id])

    if (message = swap_error(@schedule_slot, target_slot))
      render json: { status: "error", message: }, status: :unprocessable_entity
      return
    end

    ScheduleSlot.transaction do
      source_staff_id = @schedule_slot.staff_id

      @schedule_slot.update!(staff_id: target_slot.staff_id)
      target_slot.update!(staff_id: source_staff_id)
    end

    render json: { status: "success" }
  rescue ActiveRecord::RecordInvalid => e
    render json: { status: "error", message: e.message }, status: :unprocessable_entity
  end

  private

  # 変更の記録は、動かしたコマの日付の時間割で比べる
  def schedule_change_date = @schedule_slot&.work_date || Current.work_date

  def set_schedule_slot
    @schedule_slot = ScheduleSlot.find(params[:id])
  end

  def swap_error(slot_a, slot_b)
    return "別の日の時間割とは入れ替えられません。" if slot_a.work_date != slot_b.work_date
    if slot_a.rotation_group_id != slot_b.rotation_group_id && slot_a.real_range != slot_b.real_range
      return "別のローテーションとは、時間帯がまったく同じコマどうしでのみ入れ替えられます。"
    end
    "この入れ替えを行うと同じ時間帯に同じスタッフが重複して配置されてしまいます。" if double_booking?(slot_a, slot_b)
  end

  # 入れ替え後、どちらかのスタッフが同じ時間帯の別の枠にも重複して配置されてしまわないか確認する
  # （例: 8:30-9:00の田中 と 9:00-9:30の佐藤 を入れ替えると、
  #   9:00-9:30にもう1人いる田中と重複してしまうようなケースを防ぐ）。
  # 別のグループに入ることもあるので、その日のすべてのグループのコマで見る
  def double_booking?(slot_a, slot_b)
    excluded_ids = [ slot_a.id, slot_b.id ]
    staff_busy?(slot_b, slot_a.staff_id, excluded_ids) || staff_busy?(slot_a, slot_b.staff_id, excluded_ids)
  end

  # 応援隊員がほかの現場で同じ時間に入っていないかも見るため、現場で絞らずに探す
  # (スタッフは会社ごとなので、ほかの会社のコマは引っかからない)。
  # 夜勤は翌朝まで続くので、前の日・次の日のコマとも実際の日時で比べる(ShiftClock の先頭)
  def staff_busy?(slot, staff_id, excluded_ids)
    range = slot.real_range
    others = ScheduleSlot.unscoped.where(work_date: (slot.work_date - 1)..(slot.work_date + 1), staff_id: staff_id)
                         .where.not(id: excluded_ids)
    others.any? { |other| ScheduleSlot.ranges_overlap?(range, other.real_range) }
  end

  def schedule_slot_params
    params.require(:schedule_slot).permit(:staff_id, :slot_type, :post_id)
  end
end
