# 人ごとの表の［編集する］(person_edit_controller.js)。マスを押すと小さな選択(slot_menu.js。SlotChangesHelper)が出る。
# 「ほかの人と入れ替える」を選んでから、同じ時刻のほかの人のマスを押すと、そのコマの担当を入れ替える
# (場所ごとの表と同じ ScheduleSlotsController#swap)。
# 続き(同じ配置場所が続く間)の途中のマスでも、押したマスの時間のコマ(Cell#own_slot)だけを入れ替える
module PersonEditHelper
  # 押せるマスに付ける data 属性。JS はこれだけを見て、選ぶ欄の見出しと入れ替えの相手を決める
  def person_edit_cell_data(slot)
    {
      edit_slot_id: slot.id,
      edit_staff_id: slot.staff_id,
      edit_staff_name: slot.staff&.name,
      edit_start: slot.start_label,
      edit_range: slot.time_range_label,
      edit_place: slot.display_name.presence || "（名前なし）",
      action: "click->person-edit#pick"
    }.merge(slot_menu_data(slot))
  end
end
