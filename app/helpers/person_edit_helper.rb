# 人ごとの表の［編集する］(person_edit_controller.js)。マスを押すと、そのコマだけの配置を変える(場所ごとの表の ✎ と同じ
# RotationGroupsController#set_staff_override)。2人のマスを押すと入れ替える(場所ごとの表と同じ ScheduleSlotsController#swap)。
# 続き(同じ配置場所が続く間)の途中のマスでも、押したマスの時間のコマ(Cell#own_slot)だけを変える
module PersonEditHelper
  # その日の例外配置。[スタッフ, コマの始まり(「08:00」「翌02:00」)] で引く。
  # 休憩回しを共有する班では、例外の記録は人の班にあり、移した先のコマはほかの班の表に入ることがあるので、班では引かない
  # (班で引くと、移した先のマスに「例外」の印が付かず、選び直すと別の班に2つ目の例外ができる)
  def person_edit_overrides(group_ids, date)
    ScheduleOverride.where(rotation_group_id: group_ids, work_date: date)
                    .index_by { |o| [ o.staff_id, ShiftClock.label(o.start_minute) ] }
  end

  # 押せるマスに付ける data 属性。JS はこれだけを見て、選ぶ欄の見出し・送り先・今の例外を決める。
  #   edit_url    … 送り先。例外があればその例外の班(選び直しで例外を2つ作らない)、無ければそのコマの班
  #   edit_fill   … 「元の配置場所に誰かが代わりに配置につく／誰も配置につかない」を出すか。元の役割が持ち場のとき(例外が入っていれば常に。
  #                 休憩・待機に移したあと選び直しても選べるように)。全体の休憩回しの人は埋め方が効かないので出さない
  #   edit_origin … 元の配置場所の名前。例外が入っているマスは今の配置が移し先なので出さない(「元の配置場所は」とだけ)
  def person_edit_cell_data(slot, overrides, overall_reliever: false)
    override = overrides[[ slot.staff_id, slot.start_label ]]
    {
      edit_slot_id: slot.id,
      edit_staff_id: slot.staff_id,
      edit_staff_name: slot.staff&.name,
      edit_start: slot.start_label,
      edit_range: slot.time_range_label,
      edit_place: slot.display_name.presence || "（名前なし）",
      edit_fill: (slot.duty? || override.present?) && !overall_reliever ? "1" : "0",
      edit_origin: override ? "" : slot.display_name.to_s,
      edit_url: set_staff_override_rotation_group_path(override&.rotation_group_id || slot.rotation_group_id),
      edit_current: override && (override.duty? ? override.post_id.to_s : override.slot_type),
      edit_fill_value: { true => "1", false => "0" }[override&.fill_original],
      action: "click->person-edit#pick"
    }
  end
end
