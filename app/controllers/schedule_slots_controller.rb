class ScheduleSlotsController < ApplicationController
  before_action :set_schedule_slot, only: %i[update swap]

  # テキスト入力等での単体更新用
  def update
    if @schedule_slot.update(schedule_slot_params)
      render json: { status: "success", slot: @schedule_slot }
    else
      render json: { status: "error", errors: @schedule_slot.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # ドラッグ＆ドロップによる2枠間の入れ替え・移動用
  # 枠（配置場所・時間帯・種別）はそのままに、担当するスタッフ（staff_id）だけを入れ替える
  def swap
    target_slot = ScheduleSlot.find(params[:target_slot_id])

    if double_booking?(@schedule_slot, target_slot)
      render json: { status: "error", message: "この入れ替えを行うと同じ時間帯に同じスタッフが重複して配置されてしまいます。" }, status: :unprocessable_entity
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

  def set_schedule_slot
    @schedule_slot = ScheduleSlot.find(params[:id])
  end

  # 入れ替え後、どちらかのスタッフが同じ時間帯の別の枠にも重複して配置されてしまわないか確認する
  # （例: 8:30-9:00の田中 と 9:00-9:30の佐藤 を入れ替えると、
  #   9:00-9:30にもう1人いる田中と重複してしまうようなケースを防ぐ）
  def double_booking?(slot_a, slot_b)
    return true if slot_a.rotation_group_id != slot_b.rotation_group_id
    return true if slot_a.work_date != slot_b.work_date

    excluded_ids = [slot_a.id, slot_b.id]
    staff_already_at?(slot_b.start_time, slot_a.staff_id, excluded_ids) ||
      staff_already_at?(slot_a.start_time, slot_b.staff_id, excluded_ids)
  end

  def staff_already_at?(start_time, staff_id, excluded_ids)
    ScheduleSlot.where(rotation_group_id: @schedule_slot.rotation_group_id, work_date: @schedule_slot.work_date, start_time: start_time, staff_id: staff_id)
                .where.not(id: excluded_ids)
                .exists?
  end

  def schedule_slot_params
    params.require(:schedule_slot).permit(:staff_id, :slot_type, :post_id)
  end
end