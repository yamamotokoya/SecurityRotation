# 人ごとの表の［編集する］(person_edit_controller.js)。マスを押すと、そのコマだけの配置を変える(場所ごとの表の ✎ と同じ
# RotationGroupsController#set_staff_override)。2人のマスを押すと入れ替える(場所ごとの表と同じ ScheduleSlotsController#swap)。
# 続き(同じ配置場所が続く間)の途中のマスでも、押したマスの時間のコマ(Cell#own_slot)だけを変える
module PersonEditHelper
  # その日の例外配置。[班, スタッフ, コマの始まり(「08:00」「翌02:00」)] で引く
  def person_edit_overrides(boards, date)
    ScheduleOverride.where(rotation_group_id: boards.map { |board| board[:rotation_group].id }, work_date: date)
                    .index_by { |o| [ o.rotation_group_id, o.staff_id, ShiftClock.label(o.start_minute) ] }
  end

  # 押せるマスに付ける data 属性。JS はこれだけを見て、選ぶ欄の見出し・送り先・今の例外を決める
  def person_edit_cell_data(slot, overrides)
    override = overrides[[ slot.rotation_group_id, slot.staff_id, slot.start_label ]]
    {
      edit_slot_id: slot.id,
      edit_staff_id: slot.staff_id,
      edit_staff_name: slot.staff&.name,
      edit_start: slot.start_label,
      edit_range: slot.time_range_label,
      edit_place: slot.display_name.presence || "（名前なし）",
      edit_duty: slot.duty? ? "1" : "0",
      edit_url: set_staff_override_rotation_group_path(slot.rotation_group_id),
      edit_current: override && (override.duty? ? override.post_id.to_s : override.slot_type),
      edit_fill: { true => "1", false => "0" }[override&.fill_original],
      action: "click->person-edit#pick"
    }
  end
end
