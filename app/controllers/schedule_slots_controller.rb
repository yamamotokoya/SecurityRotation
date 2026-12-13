class ScheduleSlotsController < ApplicationController
  # 勤務を分けた現場は、動かすコマのローテーションの勤務にそろえる(ShiftScoped)
  include ShiftScoped
  include ScheduleChangeRecording
  # D(要注意)の人を手動で重要な配置場所のコマに入れたときの知らせ
  include CautionPlacementAlert
  before_action :set_schedule_slot, only: %i[update swap change]
  # 済んだ日のマスは見るだけ(日付は、そのマスの日付で見る。WorkDay.closed? の先頭)
  refuse_on_closed_day only: %i[update swap change]
  record_schedule_changes(only: :update) { "コマの担当の変更" }
  record_schedule_changes(only: :swap) { "名札の入れ替え" }
  record_schedule_changes(only: :change) { "コマの変更(#{@change_summary})" }

  # テキスト入力等での単体更新用
  def update
    if open_post_slot?(@schedule_slot)
      return render json: { status: "error", errors: [ OPEN_POST_SWAP_MESSAGE ] }, status: :unprocessable_entity
    end

    caution_before = caution_duty_marks([ schedule_slot_params[:staff_id].presence || @schedule_slot.staff_id ], @schedule_slot.work_date)
    if @schedule_slot.update(schedule_slot_params)
      warn_early_arrivals([ @schedule_slot ])
      add_caution_alert(caution_duty_messages(caution_before, [ @schedule_slot.staff_id ], @schedule_slot.work_date))
      render json: { status: "success", slot: @schedule_slot }
    else
      render json: { status: "error", errors: @schedule_slot.errors.full_messages }, status: :unprocessable_entity
    end
  end

  # ドラッグ＆ドロップによる2枠間の入れ替え・移動用
  # 枠（配置場所・時間帯・種別）はそのままに、担当するスタッフ（staff_id）だけを入れ替える。
  # 別のグループのコマとも、時間帯がまったく同じなら入れ替えられる
  # （例: 10:00-10:30 の正門の山本 ↔ 駐車場の鈴木）
  # 配置場所のコマは、配置場所のローテーションのまま(休憩回しでほかのローテーションの配置場所に入るコマと同じ)。
  # 休憩・待機のコマだけは、休む人のローテーションに移す(休憩のコマは休む人のローテーションに書く。
  # SharedReliefScheduler#write_memberships と同じ決め)。元のローテーションに残すと、共有リンクのローテーションごとの表で、
  # 休む人が自分の表とその表の2つに出てしまう(2026-12-11 新しく使い始めた人の目線の確かめ。救護室の人と休憩の人の入れ替え)
  def swap
    target_slot = find_slot_across_shifts(params[:target_slot_id])

    if (message = swap_error(@schedule_slot, target_slot))
      render json: { status: "error", message: }, status: :unprocessable_entity
      return
    end

    moved_ids = [ @schedule_slot.staff_id, target_slot.staff_id ]
    caution_before = caution_duty_marks(moved_ids, @schedule_slot.work_date)
    ScheduleSlot.transaction do
      source_staff_id = @schedule_slot.staff_id

      # 動かす前に、2人のローテーションを決めておく(動かしたあとのコマで数えると、入れ替えたコマに引きずられる)
      homes = { source_staff_id => home_group_id(source_staff_id, @schedule_slot, target_slot),
                target_slot.staff_id => home_group_id(target_slot.staff_id, target_slot, @schedule_slot) }
      @schedule_slot.update!(staff_id: target_slot.staff_id)
      target_slot.update!(staff_id: source_staff_id)
      [ @schedule_slot, target_slot ].each do |slot|
        home = homes[slot.staff_id]
        slot.update!(rotation_group_id: home) if !slot.duty? && home && slot.rotation_group_id != home
      end
    end
    warn_early_arrivals([ @schedule_slot, target_slot ])
    add_caution_alert(caution_duty_messages(caution_before, moved_ids, @schedule_slot.work_date))

    render json: { status: "success" }
  rescue ActiveRecord::RecordInvalid => e
    render json: { status: "error", message: e.message }, status: :unprocessable_entity
  end

  # 時間割のマスを押して変える(ScheduleOverride の先頭)。params[:to] は "rest"(休憩)・"reset"(元に戻す)・配置場所の ID。
  # 選べる配置場所は、そのコマの時刻に「必要な時間」が重なる、その日に必要な配置場所だけ(SlotChoices)。
  # 変えたら、そのローテーションの時間割を、変えたマスの時刻から後だけ作り直す(休憩回しを共有していれば、まとまりごと)。
  # それより前のコマ(済んだ時間・手動の入れ替え)は変えない(来た時刻から後だけ組み直すのと同じ。2026-11-27)。抜けた配置場所は空けたまま
  # どこにも組み込まない必要な時間の配置場所(OpenPostFiller)のマスを変えたときは、その人のローテーションのマスとして変え、
  # そのローテーションを作り直す(その配置場所は、抜けた時刻を空けたままにする。ScheduleOverride の先頭の決まりと同じ)
  def change
    slot = @schedule_slot
    to = params[:to].to_s
    @change_summary = "#{slot.staff&.name}さん #{slot.start_label}"
    group = editable_group(slot)
    message = group ? change_error(slot, to, group) : "この人のローテーションが見つからないため、変えられません。"
    if message
      render json: { status: "error", message: }, status: :unprocessable_entity
      return
    end

    caution_before = caution_duty_marks([ slot.staff_id ], slot.work_date)
    ScheduleSlot.transaction do
      # 同じ人・同じ時刻の変更は1つ(ローテーションをまたいでも)
      ScheduleOverride.where(work_date: slot.work_date, staff_id: slot.staff_id).select { |c| c.start_minute == slot.start_minute }.each(&:destroy!)
      unless to == "reset"
        attrs = to == "rest" ? { slot_type: :rest, post: nil } : { slot_type: :duty, post: Post.find(to) }
        # 抜ける配置場所は、変えたときに入っていた配置場所(作り直すときに、その時の持ち場で書き直す)
        group.schedule_overrides.create!(attrs.merge(staff_id: slot.staff_id, work_date: slot.work_date,
                                                                   start_time: slot.start_time, next_day: slot.next_day,
                                                                   vacated_post_id: (slot.post_id if slot.duty?)))
      end
      raise ActiveRecord::Rollback unless RotationScheduleGenerator.new(group, date: slot.work_date,
                                                                        assignments: WorkDay.for(slot.work_date).assignments,
                                                                        from_minute: slot.start_minute).call

      @changed = true
    end

    if @changed
      flash[:notice] = change_notice(slot, to)
      add_caution_alert(caution_duty_messages(caution_before, [ slot.staff_id ], slot.work_date))
      render json: { status: "success" }
    else
      render json: { status: "error", message: "時間割の作り直しに失敗したため、変えませんでした。" }, status: :unprocessable_entity
    end
  end

  private

  # どこにも組み込まない必要な時間の配置場所(OpenPostFiller)のコマか
  def open_post_slot?(slot) = OpenPostFiller.targets(slot.work_date).values.any? { |group| group.id == slot.rotation_group_id }

  OPEN_POST_SWAP_MESSAGE = "休憩中の人が入る配置場所のコマは、名札の入れ替えができません。名札を押して「休憩にする」などで変えてください。".freeze

  # マスの変更を書くローテーション。どこにも組み込まない配置場所のコマなら、その人のローテーション(無ければ nil)
  def editable_group(slot)
    return slot.rotation_group unless open_post_slot?(slot)

    open_ids = OpenPostFiller.targets(slot.work_date).values.map(&:id)
    home_id = ScheduleSlot.where(work_date: slot.work_date, staff_id: slot.staff_id).where.not(rotation_group_id: open_ids)
                          .group(:rotation_group_id).order(Arel.sql("COUNT(*) DESC")).count.keys.first ||
      RotationGroupStaff.where(work_date: slot.work_date, staff_id: slot.staff_id).where.not(rotation_group_id: open_ids).pick(:rotation_group_id)
    RotationGroup.find_by(id: home_id)
  end

  def change_error(slot, to, group = slot.rotation_group)
    return "名札が見つかりません。" unless slot.staff
    return nil if to == "reset"

    group_ids = RotationScheduleGenerator.bundle_for(group, slot.work_date).map(&:id)
    arrival = RotationGroupStaff.arrivals_on(slot.work_date, group_ids:)[slot.staff_id]
    return "#{RotationGroupStaff.arrival_text(slot.staff, arrival)}ます。来る時刻より前のコマは変えられません。" if arrival && slot.start_minute < arrival
    return nil if to == "rest"

    "その時刻に必要な時間の配置場所を選んでください。" unless SlotChoices.new(slot.work_date).posts_for(slot).any? { |post| post.id.to_s == to }
  end

  def change_notice(slot, to)
    case to
    when "reset" then "#{slot.start_label}〜の#{slot.staff.name}さんを、自動の配置に戻しました。"
    when "rest" then "#{slot.start_label}〜の#{slot.staff.name}さんを休憩にしました。抜けた配置場所は空けたままです。"
    else "#{slot.start_label}〜の#{slot.staff.name}さんを「#{Post.find(to).name}」に回しました。抜けた配置場所は空けたままです。"
    end
  end

  # 来る時刻(RotationGroupStaff の先頭)より前のコマに人を入れたときは、止めずに上の帯で知らせる
  # (画面は読み直すので flash に入れる)
  def warn_early_arrivals(slots)
    messages = slots.filter_map do |slot|
      next unless slot.staff

      group_ids = RotationScheduleGenerator.bundle_for(slot.rotation_group, slot.work_date).map(&:id)
      arrival = RotationGroupStaff.arrivals_on(slot.work_date, group_ids:)[slot.staff_id]
      "#{RotationGroupStaff.arrival_text(slot.staff, arrival)}る予定です。" if arrival && slot.start_minute < arrival
    end
    flash[:alert] = messages.uniq.join if messages.any?
  end

  # 変更の記録は、動かしたコマの日付の時間割で比べる
  def schedule_change_date = @schedule_slot&.work_date || Current.work_date

  # 済んだ日かどうかも、動かすコマの日付で見る
  def closed_day_date = @schedule_slot&.work_date || Current.work_date

  # 勤務を分けた現場では、別のタブで勤務を切り替えたあと(セッションの勤務が変わったあと)でも、
  # 押したコマを探せるよう、勤務をまたいで探す(今の現場のコマだけ)。そのあと、コマのローテーションの勤務にそろえる
  def set_schedule_slot
    @schedule_slot = find_slot_across_shifts(params[:id])
    follow_group_shift(RotationGroup.unscoped.find_by(id: @schedule_slot.rotation_group_id, site_id: Current.site.id))
  end

  # 今の現場の、全部の勤務のコマから探す(ほかの現場・会社のコマは見つからない)
  def find_slot_across_shifts(id)
    ScheduleSlot.unscoped.where(rotation_group_id: RotationGroup.unscoped.where(site_id: Current.site&.id).select(:id)).find(id)
  end

  # 入れ替えで休憩・待機のコマに入る人のローテーション。その日のほかのコマがいちばん多いローテーション
  # (どこにも組み込まない配置場所のコマは数えない。OpenPostFiller#undo_previous! と同じ)。
  # ほかにコマが無ければ、その人が入れ替える前にいたコマのローテーション
  def home_group_id(staff_id, own_slot, other_slot)
    return nil unless staff_id

    open_ids = OpenPostFiller.targets(own_slot.work_date).values.map(&:id)
    ScheduleSlot.where(work_date: own_slot.work_date, staff_id:).where.not(id: [ own_slot.id, other_slot.id ])
                .where.not(rotation_group_id: open_ids).pluck(:rotation_group_id).tally.max_by(&:last)&.first ||
      own_slot.rotation_group_id
  end

  def swap_error(slot_a, slot_b)
    return "別の日の時間割とは入れ替えられません。" if slot_a.work_date != slot_b.work_date
    return "別の勤務の時間割とは入れ替えられません。" if shift_id_of(slot_a) != shift_id_of(slot_b)
    return OPEN_POST_SWAP_MESSAGE if open_post_slot?(slot_a) || open_post_slot?(slot_b)
    if slot_a.rotation_group_id != slot_b.rotation_group_id && slot_a.real_range != slot_b.real_range
      return "別のローテーションとは、時間帯がまったく同じコマどうしでのみ入れ替えられます。"
    end
    "この入れ替えを行うと同じ時間帯に同じスタッフが重複して配置されてしまいます。" if double_booking?(slot_a, slot_b)
  end

  def shift_id_of(slot) = RotationGroup.unscoped.where(id: slot.rotation_group_id).pick(:site_shift_id)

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
