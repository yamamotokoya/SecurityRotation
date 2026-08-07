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
  def swap
    target_slot = ScheduleSlot.find(params[:target_slot_id])

    ScheduleSlot.transaction do
      # staff_id と slot_type を相互に入れ替え
      source_staff_id = @schedule_slot.staff_id
      source_slot_type = @schedule_slot.slot_type

      @schedule_slot.update!(
        staff_id: target_slot.staff_id,
        slot_type: target_slot.slot_type
      )

      target_slot.update!(
        staff_id: source_staff_id,
        slot_type: source_slot_type
      )
    end

    render json: { status: "success" }
  rescue ActiveRecord::RecordInvalid => e
    render json: { status: "error", message: e.message }, status: :unprocessable_entity
  end

  private

  def set_schedule_slot
    @schedule_slot = ScheduleSlot.find(params[:id])
  end

  def schedule_slot_params
    params.require(:schedule_slot).permit(:staff_id, :slot_type, :post_id)
  end
end