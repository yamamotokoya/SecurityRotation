# 勤務を分ける・分けない(SiteShift の先頭)を保存する。現場の登録(SiteSetupsController)・会社の設定の現場の行
# (SitesController#update)・勤務の編集(SiteShiftsController)の3つの画面で同じ決まりにする。
#
# 送られてくるもの(site_shifts_controller.js が作る):
# - site[split]: "1" 分ける / "0" 分けない。無ければ勤務には触らない(始業・終業だけ変えたとき)
# - site[site_shifts_attributes][番号]: id・name・start_time・end_time・auto_name・_destroy(並び順は送られた順)
# - confirm_clear: "1" … 使用中の現場を分けると消える時間割(Site#split_impact)を、画面の確認で見て OK した印
#
# 使用中の現場を分けるときは、確認を通っていなければ保存しない(画面の確認を通らない送信でも消さない)。
# 分けたら、今日以降のまだ済んでいない、分ける前の時間割を消す(Site#clear_unsplit_schedules!)。
# 「分けない」に戻すときは勤務を全部消す(最後の勤務が消えると Site#unsplit! が動く。出勤は残る)
module SiteShiftSaving
  extend ActiveSupport::Concern

  private

  # 保存できたら nil、できなければ理由の文を返す。保存したことの知らせは @site_shift_notice に入れる
  def save_site_shifts(site)
    split = params.dig(:site, :split)
    return nil unless split.in?(%w[0 1])

    Current.set(site:, site_shift: nil) do
      split == "1" ? split_site_shifts(site) : unsplit_site_shifts(site)
    end
  end

  def unsplit_site_shifts(site)
    shifts = site.shift_list
    return nil if shifts.empty?

    freed = freed_posts_note(site, shifts.map(&:id), "1日を通して使うようになります")
    # 最初の勤務(早番)の設定を元へ戻してから、後ろの勤務から消す(作り手の決め 3)。前から消すと、早番を消した時点で
    # 勤務が1つになって Site#unsplit! が動き、残った遅番の値で元を上書きしていた(2026-12-17 レビュー)
    SiteShift.transaction do
      RotationGroup.restore_from_first_shift!(site)
      shifts.reverse_each(&:destroy!)
    end
    @site_shift_notice = "勤務を分けない形に戻しました。出勤は残っています。勤務ごとの時間割は記録に残して消しました。#{freed}"
    nil
  end

  def split_site_shifts(site)
    rows = submitted_shift_rows
    kept = rows.reject { |row| row[:_destroy] == "1" }
    return "勤務を2つ以上にしてください（1つだけなら「分けない」を選びます）。" if kept.size < 2
    return "勤務は#{SiteShift::MAX}つまでです。" if kept.size > SiteShift::MAX

    was_split = site.split_shifts?
    impact = was_split ? nil : site.split_impact
    clearing = impact && impact[:slots].positive?
    if clearing && params[:confirm_clear] != "1"
      return "これからの時間割（#{impact[:dates].size}日分）が消えるため、まだ分けていません。もう一度保存し、確認で「OK」を押してください。"
    end

    before = shift_snapshot(site) if was_split
    removed_ids = rows.select { |row| row[:_destroy] == "1" && row[:id].present? }.map { |row| row[:id].to_i }
    freed = freed_posts_note(site, removed_ids, "全部の勤務で使うようになります") if was_split
    saved = Site.transaction do
      next false unless site.update(site_shifts_attributes: rows)

      site.clear_unsplit_schedules! if clearing
      true
    end
    return shift_error_message(site) unless saved

    @site_shift_notice =
      if !was_split then "勤務を分けました。出勤登録・配置・時間割は、勤務ごとに分かれます。"
      elsif before == shift_snapshot(site) then "勤務は変わっていません。"
      else "勤務を保存しました。"
      end
    @site_shift_notice += freed if freed.present?
    @site_shift_notice += "前に作ったこれからの時間割（#{impact[:dates].size}日分）は消しました。勤務ごとに作り直してください。" if clearing
    # 勤務の時刻を変えて、2つの勤務に入っている人の時間が重なるようになったら知らせる(止めない。Site#shift_overlap_notices)
    overlaps = site.shift_overlap_notices
    @site_shift_notice += overlaps.map { |text| "#{text}。" }.join if overlaps.any?
    nil
  end

  # 勤務を消すと、その勤務だけで使っていた配置場所(必要な勤務。Post の先頭)は行が無くなり、残る勤務の全部で使う(作り手の決め 1 の案A)。
  # 消す前に「遅番だけの配置場所「閉館」は、全部の勤務で使うようになります。」を作る。該当が無ければ nil
  def freed_posts_note(site, removed_ids, outcome)
    return nil if removed_ids.empty?

    names = site.shift_list.to_h { |shift| [ shift.id, shift.name ] }
    rows = PostSiteShift.unscoped.where(site_shift_id: names.keys).pluck(:post_id, :site_shift_id).group_by(&:first)
    freed = rows.filter_map do |post_id, pairs|
      ids = pairs.map(&:last)
      [ names.keys.select { |id| ids.include?(id) }.map { |id| names[id] }.join("・"), post_id ] if (ids - removed_ids).empty?
    end
    return nil if freed.empty?

    post_names = Post.unscoped.where(site_id: site.id, id: freed.map(&:last)).order(:name).pluck(:id, :name).to_h
    freed.group_by(&:first).map do |label, pairs|
      "#{label}だけの配置場所「#{pairs.filter_map { |_, id| post_names[id] }.join('」「')}」は、#{outcome}。"
    end.join
  end

  # 送られた順に並び順を付ける。名前を自動にする行(auto_name が "1" か名前が空)は、名前をサーバーで付ける
  def submitted_shift_rows
    raw = params.dig(:site, :site_shifts_attributes)
    return [] unless raw.respond_to?(:to_unsafe_h) || raw.is_a?(Hash)

    raw = raw.to_unsafe_h if raw.respond_to?(:to_unsafe_h)
    position = 0
    raw.sort_by { |key, _| key.to_s.to_i }.filter_map do |_, row|
      next unless row.is_a?(Hash)

      row = ActionController::Parameters.new(row).permit(:id, :name, :start_time, :end_time, :auto_name, :_destroy).to_h.symbolize_keys
      next if row[:id].blank? && row[:_destroy] == "1"

      auto = row[:auto_name] != "0" || row[:name].blank?
      row[:auto_name] = auto
      row[:name] = auto ? nil : row[:name].to_s.strip
      unless row[:_destroy] == "1"
        row[:position] = position
        position += 1
      end
      row
    end
  end

  # 勤務の名前・時刻・並び(何も変えずに保存したかを見る)
  def shift_snapshot(site)
    site.shift_list.map { |shift| [ shift.id, shift.name, shift.start_time&.strftime("%H:%M"), shift.end_time&.strftime("%H:%M"), shift.position ] }
  end

  def shift_error_message(site)
    messages = site.errors.full_messages
    messages += site.site_shifts.flat_map { |shift| shift.errors.full_messages }
    messages.uniq.join("。").presence || "勤務を保存できませんでした。"
  end
end
