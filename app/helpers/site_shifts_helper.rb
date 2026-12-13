# 勤務を分ける(SiteShift の先頭)の画面の部品
module SiteShiftsHelper
  # site_shifts_controller.js に渡す値。mode: "guide"(9時間を超えたら出す)か "edit"(いつも出す)。
  # impact: 使用中の現場を分けると消える時間割(Site#split_impact)
  def site_shifts_data(site, mode:, impact: nil)
    impact ||= { dates: [], slots: 0 }
    {
      controller: "site-shifts",
      site_shifts_mode_value: mode,
      site_shifts_max_value: SiteShift::MAX,
      site_shifts_guide_minutes_value: Site::SPLIT_GUIDE_MINUTES,
      site_shifts_start_value: site.default_start_time&.strftime("%H:%M"),
      site_shifts_end_value: site.default_end_time&.strftime("%H:%M"),
      site_shifts_was_split_value: site.persisted? && site.split_shifts?,
      site_shifts_impact_days_value: impact[:dates].size,
      site_shifts_impact_slots_value: impact[:slots]
    }
  end

  # 「早番 07:00〜15:00・遅番 14:00〜22:00」
  def shift_list_label(shifts)
    shifts.map { |shift| "#{shift.name} #{shift.hours_label}" }.join("・")
  end

  # 始業から終業までの「15時間」「9時間30分」
  def hours_length_label(minutes)
    hours, rest = minutes.divmod(60)
    rest.zero? ? "#{hours}時間" : "#{hours}時間#{rest}分"
  end
end
