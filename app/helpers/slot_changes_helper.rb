# 時間割のマスの変更(ScheduleOverride の先頭)を、場所ごとの表・人ごとの表・配置場所の時間割に出すための手伝い。
# マスを押したときの選択(slot_menu_controller.js)が読む data 属性と、「変更」の印・「（休憩で空き）」を作る
module SlotChangesHelper
  # その日の変更({ [スタッフID, 勤務日の0時からの分] => 変更 })。1つの画面で1回だけ読む
  def slot_changes_on(date)
    (@slot_changes ||= {})[date] ||= ScheduleOverride.where(work_date: date).includes(:post).to_a.index_by { |change| [ change.staff_id, change.start_minute ] }
  end

  def slot_changed?(slot) = slot_changes_on(slot.work_date).key?([ slot.staff_id, slot.start_minute ])

  # マスの変更で空けた配置場所({ [配置場所ID, 勤務日の0時からの分] => 変更 })
  def vacated_by_changes(date)
    slot_changes_on(date).values.select(&:vacated_post_id).index_by { |change| [ change.vacated_post_id, change.start_minute ] }
  end

  # 空けた配置場所の言い方(「（休憩で空き）」「（ほかへ回して空き）」)。空けていなければ nil
  def vacated_label(date, post_id, from, to)
    change = vacated_by_changes(date).find { |(id, minute), _| id == post_id && minute >= from && minute < to }&.last
    return unless change

    change.off_duty? ? "（休憩で空き）" : "（ほかへ回して空き）"
  end

  # マスを押したときの選択に使う data 属性(slot_menu_controller.js)。
  #   menu_title   … 「伊藤さん 08:00〜09:00 正面ゲート」
  #   change_url   … 送り先(ScheduleSlotsController#change)
  #   choices      … その時刻に必要な時間が重なる配置場所 [[ID, 名前], ...](SlotChoices)
  #   changed      … 変えてあるマスか(「元に戻す」を出す)
  #   off          … 今が休憩・待機か(「休憩にする」を出さない)
  def slot_menu_data(slot)
    @slot_choices ||= {}
    choices = (@slot_choices[slot.work_date] ||= SlotChoices.new(slot.work_date)).posts_for(slot)
    {
      menu_title: "#{slot.staff&.name}さん #{slot.time_range_label} #{slot.display_name.presence || '（名前なし）'}",
      change_url: change_schedule_slot_path(slot),
      choices: choices.map { |post| [ post.id, post.name ] }.to_json,
      changed: slot_changed?(slot) ? "1" : "0",
      off: slot.duty? ? "0" : "1"
    }
  end
end
