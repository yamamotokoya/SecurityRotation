class StaffsController < ApplicationController
  before_action :set_staff, only: %i[ show edit update destroy ]

  # GET /staffs or /staffs.json
  # 出勤登録(毎日の画面)。1人1行のスイッチで出勤・休みを切り替え、終わったら［配置から時間割まで作る］。
  # 登録・編集は manage(スタッフの登録・編集)に分ける。人数が多くても1ページに全員を出す
  def index
    staffs = Staff.in_current_site.includes(:site_staffs).to_a
    @site_staff_count = staffs.size
    # 一覧の各行で出勤状況・評価を1人ずつ問い合わせないよう、まとめて読み込む
    @attending_ids = Staff.attending_on(Current.work_date).ids.to_set
    # 出勤を付け終わったら、この画面から［配置から時間割まで作る］を押せるようにする(ROADMAP 2-14)
    plan_posts = Post.active_on(Current.work_date).to_a
    @plan_posts_count = plan_posts.size
    # 必要人数は、その日の必要な配置場所の同時に要る人数(DailyPlanBuilder.staff_shortage と同じ数え方。
    # 必要な時間のある配置場所は、その時間だけ数える。一日中の配置場所だけなら必要人数の合計)
    @plan_required = Post.peak_need(plan_posts)
    # 出勤者が足りないときは、押す前の確認に配置の画面と同じ一文を出す
    @plan_shortage = DailyPlanBuilder.staff_shortage(plan_posts, @attending_ids.size)
    @plan_redo = Current.work_day.assignments.present? || ScheduleSlot.where(work_date: Current.work_date).exists?
    # 勤務を分けた現場(SiteShift の先頭)は、勤務ごとの出勤・必要人数と、1人ずつ勤務ごとのスイッチ
    load_shift_attendance if split_site?
    # 毎朝使うのは名前で探すことだけ。並び順は現場の既定のまま
    @filter = StaffListFilter.new(staffs, params.permit(:name))
    staffs = @filter.filtered
    @score_book = ScoreBook.new(staffs, Current.work_date)
    @staffs = StaffListOrder.new(staffs, key: Current.site.staff_sort, score_book: @score_book).sorted
    load_schedule_additions
    load_previous_attendance
  end

  # スタッフの登録・編集(最初に登録するとき・人が増えたときの画面)。出勤の切り替えは出さない
  def manage
    staffs = Staff.in_current_site.includes(:site_staffs, :qualifications).to_a
    @filter = StaffListFilter.new(staffs, params)
    @site_staff_count = staffs.size
    staffs = @filter.filtered
    @score_book = ScoreBook.new(staffs, Current.work_date)
    # 並び順は、選んだものがなければ現場の既定
    @order = StaffListOrder.new(staffs, key: params[:sort].presence || Current.site.staff_sort, score_book: @score_book)
    @staffs = @order.sorted
  end

  # 今の並び順を、この現場のスタッフ一覧の既定にする
  def default_sort
    if Current.site.update(staff_sort: params[:sort])
      redirect_to manage_staffs_path(sort: params[:sort]), notice: "スタッフ一覧の並び順の既定を「#{StaffListOrder::KEYS[params[:sort]]}」にしました。この現場を見る人みんなに効きます。"
    else
      redirect_to manage_staffs_path, alert: "並び順を選んでください。"
    end
  end

  # 評価の目安(この現場の設定)。次に評価を見るときから使う
  def grade_settings
    site = Current.site
    if site.update(params.expect(site: [ :grade_b_days, :grade_a_days, :grade_drop_gap_days ]))
      redirect_to manage_staffs_path(anchor: "grade-settings"),
        notice: "評価の目安を「B 出勤#{site.grade_b_days}日・A 出勤#{site.grade_a_days}日・" \
                "#{site.grade_drop_gap_days}日あいたら1段下げる」にしました。"
    else
      redirect_to manage_staffs_path(anchor: "grade-settings"), alert: site.errors.full_messages.join("。")
    end
  end

  # GET /staffs/1 or /staffs/1.json
  def show
  end

  # GET /staffs/new
  def new
    @staff = Staff.new
  end

  # GET /staffs/1/edit
  def edit
    load_ng_pairs
  end

  # POST /staffs or /staffs.json
  def create
    @staff = Staff.new(staff_params)
    if handle_roster_match
      # 名簿の人に加えたとき・止めたときは、その場で登録した資格を使わないので消す(Qualification の先頭)
      Qualification.prune_unused!
      return
    end

    respond_to do |format|
      if save_staff { @staff.save }
        format.html { redirect_to manage_staffs_path, notice: "「#{@staff.name}」さんをスタッフに登録しました。" }
        format.json { render :show, status: :created, location: @staff }
      else
        format.html { render :new, status: :unprocessable_content }
        format.json { render json: @staff.errors, status: :unprocessable_content }
      end
    end
  end

  # PATCH/PUT /staffs/1 or /staffs/1.json
  def update
    respond_to do |format|
      if save_staff { @staff.update(staff_params) }
        format.html { redirect_to manage_staffs_path, notice: "「#{@staff.name}」さんの情報を更新しました。", status: :see_other }
        format.json { render :show, status: :ok, location: @staff }
      else
        format.html do
          load_ng_pairs
          render :edit, status: :unprocessable_content
        end
        format.json { render json: @staff.errors, status: :unprocessable_content }
      end
    end
  end

  # DELETE /staffs/1 or /staffs/1.json
  # この現場から外すだけで、会社の名簿には残す(名簿からの削除は会社の設定画面で管理者が行う)
  def destroy
    @staff.leave_current_site!

    respond_to do |format|
      format.html { redirect_to manage_staffs_path, notice: "「#{@staff.name}」さんをこの現場のスタッフ一覧から削除しました（会社の名簿には残っています）。", status: :see_other }
      format.json { head :no_content }
    end
  end

  # 名簿の CSV を読み、貼り付けと同じ確認画面(列の割り当てつき)を出す。すぐには登録しない。
  # 読んだ表はタブ区切りの文字に直し、確認画面の隠し欄で持つ(読み直し・登録は貼り付けと同じ流れ)
  def import
    render_roster_confirm(StaffCsvReader.call(params[:file]), source: :csv)
  rescue StaffCsvReader::Error => e
    redirect_to manage_staffs_path, alert: e.message
  end

  # エクセルの名簿の列をコピーして貼り付けた文字を読み、確認画面を出す。
  # 読んだ行はセッション(クッキー)に入りきらないことがあるので、
  # フォームは Turbo を使わずに送ってもらい、確認画面をそのまま返す。
  # 確認画面の「列の割り当て」を直して「この割り当てで読み直す」を押すと、貼り付けた文字(隠し欄)と
  # 割り当て(columns[]・header)をつけてここへもう一度送られ、その割り当てで読み直す
  # CSV の確認画面からの読み直し(source=csv)もここに来る
  def paste_confirm
    render_roster_confirm(params[:roster_text].to_s, source: params[:source] == "csv" ? :csv : :paste)
  end

  # 貼り付けた名簿の確認画面から登録する。社員番号が空の行も、名前があれば新しい人として登録する
  def paste_save
    count, skipped, failures = save_roster_rows
    alerts = []
    alerts << "#{failures.size}人は登録できませんでした（#{failures.first(3).join('、')}#{' ほか' if failures.size > 3}）。" if failures.any?
    if skipped > 0
      alerts << attendance_skipped_message(skipped)
      flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
    end
    flash[:alert] = alerts.join(" ") if alerts.any?

    if count > 0
      notice =
        if attend_param? && skipped > 0
          # 上限で出勤にしなかった人がいるときは、全員が出勤になったと読めないように書く
          limit = AttendanceLimit.new
          plan = Current.organization.personal_paid? ? "個人プラン" : "無料プラン"
          "#{count}人を登録し、#{plan}なので#{limit.limit}人まで#{helpers.work_day_word}の出勤にしました。"
        else
          "#{count}人をスタッフに登録しました（#{attend_param? ? "#{helpers.work_day_word}の出勤にもしました" : '出勤にはしていません'}）。"
        end
      redirect_to manage_staffs_path, notice:
    elsif failures.any?
      redirect_to manage_staffs_path
    else
      redirect_to manage_staffs_path, alert: "登録する人がいませんでした（チェックが外れているか、名前が空欄です）。"
    end
  rescue StandardError => e
    redirect_to manage_staffs_path, alert: "登録できませんでした: #{e.message}"
  end

  # ★ 追加：本日の出勤/休み切り替えアクション
  # チェックを付けた人をまとめて出勤にする。休みに戻すのは1人ずつ(toggle_attendance)
  def attend
    return attend_shift_bulk if split_site?

    attending_ids = Staff.attending_on(Current.work_date).select(:id)
    staffs = Staff.in_current_site.where(id: Array(params[:staff_ids]).compact_blank).where.not(id: attending_ids).to_a
    return redirect_back(fallback_location: staffs_path, alert: "出勤にする人を選んでください。") if staffs.empty?

    limit = AttendanceLimit.new
    unless limit.allows_adding?(staffs.size)
      left = [ limit.limit - limit.attending_count, 0 ].max
      return redirect_back fallback_location: staffs_path, alert: "#{staffs.size}人を選びましたが、あと#{left}人までしか出勤にできません。#{limit.message}",
                           flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    attend_all!(staffs)
    names = staffs.map { |staff| "「#{staff.name}」さん" }
    flash[:notice] = "#{names.first(3).join('、')}#{"ほか#{names.size - 3}名" if names.size > 3}を#{helpers.work_day_word}の『出勤』にしました。"
    redirect_back fallback_location: staffs_path
  end

  # 前の日(直近で出勤のあった日。WorkHistory.last_date_before)に出勤した人を、この日も出勤にする(2026-12-11)。
  # この日にまだ出勤になっていない人だけ足す(すでに出勤の人はそのまま)。休みは「出勤の記録が無い」ことなので、
  # スイッチで休みにした人と、まだ付けていない人は見分けられない。そのため画面のボタンは、この日の出勤が
  # まだ0人のときだけ出す(staffs/index)。間違えたら、その人のスイッチで1人ずつ休みに戻せる。
  # 無料プランの上限を超えるときは、まとめて出勤にする(attend)と同じく、1人も付けずに理由を出す
  def attend_previous
    return attend_previous_shifts if split_site?

    previous = WorkHistory.last_date_before(Current.work_date)
    staffs = previous ? Staff.attending_on(previous).where.not(id: Staff.attending_on(Current.work_date).select(:id)).to_a : []
    if staffs.empty?
      message = previous ? "#{helpers.japanese_date_label(previous)}に出勤した人は、もう全員出勤になっています。" : "前に出勤した日が見つかりません。来る人のスイッチを押して「出勤」にしてください。"
      return redirect_back(fallback_location: staffs_path, alert: message)
    end

    limit = AttendanceLimit.new
    unless limit.allows_adding?(staffs.size)
      left = [ limit.limit - limit.attending_count, 0 ].max
      return redirect_back fallback_location: staffs_path, alert: "前の日の#{staffs.size}人を出勤にすると上限を超えます。あと#{left}人までしか出勤にできません。#{limit.message}来る人のスイッチを1人ずつ押してください。",
                           flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    attend_all!(staffs)
    flash[:notice] = "#{helpers.japanese_date_label(previous)}と同じ#{staffs.size}人を#{helpers.work_day_word}の『出勤』にしました。来ない人は、その人のスイッチを押して休みにしてください。"
    redirect_back fallback_location: staffs_path
  end

  def toggle_attendance
    @staff = Staff.in_current_site.find(params[:id])
    if split_site?
      return redirect_back fallback_location: staffs_path, alert: "勤務を分けた現場では、名前の横の勤務ごとのスイッチで出勤を付けます。"
    end
    today_work = @staff.work_histories.find_by(work_date: Current.work_date)

    limit = AttendanceLimit.new
    if today_work.nil? && !limit.allows_adding?
      return redirect_back fallback_location: staffs_path, alert: limit.message, flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    if today_work
      today_work.destroy
      flash_msg = "「#{@staff.name}」さんを#{helpers.work_day_word}の『休み』に変更しました。"
    else
      @staff.attend_on!(Current.work_date, nil) # 二度押しで同じ行が先にできていても例外にしない(一意の索引)
      flash_msg = "「#{@staff.name}」さんを#{helpers.work_day_word}の『出勤』に変更しました！"
      other_sites = Site.where(id: WorkHistory.unscoped.where(staff: @staff, work_date: Current.work_date)
        .where.not(site_id: Current.site.id).select(:site_id)).pluck(:name)
      if other_sites.any?
        flash[:alert] = "「#{@staff.name}」さんは、同じ日に「#{other_sites.join('」「')}」にも出勤になっています。"
      end
    end

    # 元のページ（出勤登録の画面）に戻る
    redirect_back fallback_location: staffs_path, notice: flash_msg
  end


  # 勤務を分けた現場の、勤務ごとの出勤のスイッチ(site_shift_id と on。SiteShift の先頭)。
  # 同じ人が2つの勤務に入ってよい(作り手の決め 3)。時間が重なる勤務には入れられず、その理由を名前の下に出す。
  # 勤務の合計が長くなる人は知らせる(止めない。Staff.long_shift_hours_on)
  def attendance
    @staff = Staff.in_current_site.find(params[:id])
    shift = Current.site.shift_list.find { |candidate| candidate.id.to_s == params[:site_shift_id].to_s }
    return redirect_back(fallback_location: staffs_path, alert: "勤務を選んでください。") unless shift

    on = params[:on] == "1"
    limit = AttendanceLimit.new
    if on && !limit.allows_staff?(@staff)
      return redirect_back fallback_location: staffs_path, alert: limit.message, flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    unless @staff.attend_on!(Current.work_date, shift, on:)
      message = full_sentences(@staff.errors[:base])
      flash[:attendance_error] = { "staff_id" => @staff.id, "message" => message }
      return redirect_back fallback_location: staffs_path, alert: message
    end

    if on
      flash[:notice] = "「#{@staff.name}」さんを#{helpers.work_day_word}の#{shift.name}に『出勤』にしました。"
      alerts = [ other_site_alert(@staff), long_shift_alert(@staff) ].compact
      flash[:alert] = alerts.join(" ") if alerts.any?
    else
      flash[:notice] = "「#{@staff.name}」さんの#{helpers.work_day_word}の#{shift.name}を『休み』にしました。"
    end
    redirect_back fallback_location: staffs_path
  end

  private
    # まだ出勤が0人の日に［前の日と同じ人を出勤にする］を出すための、前の日(直近で出勤のあった日)とその人数(attend_previous)。
    # 時間割に人を足しているとき・済んだ日は出さない
    def load_previous_attendance
      return if @attending_ids.any? || @add_mode || work_day_closed?

      @previous_date = WorkHistory.last_date_before(Current.work_date)
      if @split && @previous_date
        plan = previous_shift_plan(@previous_date)
        @previous_count = plan[:pairs].map(&:first).uniq.size
        @previous_undecided = plan[:undecided]
      else
        @previous_count = @previous_date ? Staff.attending_on(@previous_date).count : 0
      end
    end

    def split_site? = Current.site.split_shifts?

    # 勤務ごとの出勤の人数と必要人数(勤務の時間で数える。DailyPlanBuilder.staff_shortage と同じ数え方)、
    # 1人ずつの出勤している勤務、勤務が決まっていない人(分ける前に付けた出勤)、勤務の合計が長い人
    def load_shift_attendance
      @split = true
      @shifts = Current.site.shift_list
      # まとめて出勤の勤務の選び始め。この勤務にもう入っている人には、チェック欄を出さない(staffs/_attendance_row)
      @bulk_shift = Current.site_shift || SiteShift.current_for(Current.site) || @shifts.first
      pairs = WorkHistory.where(work_date: Current.work_date, staff_id: Staff.in_current_site.select(:id)).distinct.pluck(:staff_id, :site_shift_id)
      @shift_ids_by_staff = pairs.group_by(&:first).transform_values { |rows| rows.map(&:last) }
      @undecided_ids = @shift_ids_by_staff.select { |_, ids| ids.compact.empty? }.keys.to_set
      @shift_summaries = @shifts.map do |shift|
        Current.set(site_shift: shift) do
          posts = Post.active_on(Current.work_date).to_a
          attending = pairs.count { |_, shift_id| shift_id == shift.id }
          { shift:, attending:, required: Post.peak_need(posts, *shift.window),
            shortage: DailyPlanBuilder.staff_shortage(posts, attending, *shift.window) }
        end
      end
      @plan_shortage = nil
      @long_shift_minutes = Staff.long_shift_hours_on(Current.work_date).transform_keys(&:id)
      @attendance_limit = AttendanceLimit.new.limit
    end

    # まとめて出勤(勤務を分けた現場)。選んだ勤務に、チェックを付けた人を出勤にする
    def attend_shift_bulk
      shift = Current.site.shift_list.find { |candidate| candidate.id.to_s == params[:site_shift_id].to_s }
      return redirect_back(fallback_location: staffs_path, alert: "出勤にする勤務を選んでください。") unless shift

      staffs = Staff.in_current_site.where(id: Array(params[:staff_ids]).compact_blank)
                    .where.not(id: Staff.attending_on(Current.work_date, shift:).select(:id)).to_a
      return redirect_back(fallback_location: staffs_path, alert: "出勤にする人を選んでください。") if staffs.empty?

      return if refuse_over_limit(staffs, "#{staffs.size}人を選びましたが、")

      attended, failed = attend_shift_all!(staffs.map { |staff| [ staff, shift ] })
      if attended.any?
        names = attended.map { |staff, _| "「#{staff.name}」さん" }
        flash[:notice] = "#{names.first(3).join('、')}#{"ほか#{names.size - 3}名" if names.size > 3}を#{helpers.work_day_word}の#{shift.name}に『出勤』にしました。"
      end
      flash[:alert] = [ flash[:alert], failed.presence&.join(" ") ].compact.join(" ").presence
      redirect_back fallback_location: staffs_path
    end

    # 前の日と同じ人を、前の日と同じ勤務で出勤にする(勤務を分けた現場)。
    # 前の日が分ける前だった人(勤務の無い出勤)は出勤にせず、スイッチで選んでもらう(作り手の決め 8)
    def attend_previous_shifts
      previous = WorkHistory.last_date_before(Current.work_date)
      unless previous
        return redirect_back(fallback_location: staffs_path, alert: "前に出勤した日が見つかりません。来る人の勤務のスイッチを押して「出勤」にしてください。")
      end

      plan = previous_shift_plan(previous)
      if plan[:pairs].empty?
        message = plan[:undecided].positive? ? "#{helpers.japanese_date_label(previous)}の#{undecided_message(plan[:undecided])}" : "#{helpers.japanese_date_label(previous)}に出勤した人は、もう全員出勤になっています。"
        return redirect_back(fallback_location: staffs_path, alert: message)
      end

      staffs = plan[:pairs].map(&:first).uniq
      return if refuse_over_limit(staffs, "前の日の#{staffs.size}人を出勤にすると上限を超えます。", suffix: "来る人のスイッチを1人ずつ押してください。")

      attended, failed = attend_shift_all!(plan[:pairs])
      count = attended.map(&:first).uniq.size
      notice = "#{helpers.japanese_date_label(previous)}と同じ勤務で#{count}人を#{helpers.work_day_word}の『出勤』にしました。来ない人は、その勤務のスイッチを押して休みにしてください。"
      notice += undecided_message(plan[:undecided]) if plan[:undecided].positive?
      flash[:notice] = notice
      flash[:alert] = [ flash[:alert], failed.presence&.join(" ") ].compact.join(" ").presence
      redirect_back fallback_location: staffs_path
    end

    # 前の日の出勤から、写す [スタッフ, 勤務] と、勤務が決まっていない(分ける前の)人の数
    def previous_shift_plan(previous)
      shifts = Current.site.shift_list.index_by(&:id)
      rows = WorkHistory.where(work_date: previous, staff_id: Staff.in_current_site.select(:id)).distinct.pluck(:staff_id, :site_shift_id)
      today = WorkHistory.where(work_date: Current.work_date).pluck(:staff_id, :site_shift_id).to_set
      staffs = Staff.in_current_site.where(id: rows.map(&:first)).index_by(&:id)
      pairs = rows.filter_map do |staff_id, shift_id|
        next unless shifts[shift_id] && staffs[staff_id] && !today.include?([ staff_id, shift_id ])

        [ staffs[staff_id], shifts[shift_id] ]
      end
      attending_today = today.map(&:first).to_set
      undecided = rows.group_by(&:first).count do |staff_id, staff_rows|
        staff_rows.none? { |_, shift_id| shifts[shift_id] } && !attending_today.include?(staff_id)
      end
      { pairs:, undecided: }
    end

    def undecided_message(count) = "#{count}人は勤務が決まっていないので、スイッチで選んでください。"

    # 出勤の上限(1日の人数。勤務を合わせて人で数える)を超えるなら、理由を出して true
    def refuse_over_limit(staffs, lead, suffix: "")
      limit = AttendanceLimit.new
      new_count = staffs.count { |staff| !Staff.attending_on(Current.work_date, shift: :all).exists?(staff.id) }
      return false if limit.allows_adding?(new_count)

      left = [ limit.limit - limit.attending_count, 0 ].max
      redirect_back fallback_location: staffs_path, alert: "#{lead}あと#{left}人までしか出勤にできません。#{limit.message}#{suffix}",
                    flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
      true
    end

    # [スタッフ, 勤務] を出勤にする。[出勤にできた組, 付けられなかった理由] を返す
    def attend_shift_all!(pairs)
      attended = []
      failed = []
      WorkHistory.transaction do
        pairs.each do |staff, shift|
          if staff.attend_on!(Current.work_date, shift)
            attended << [ staff, shift ]
          else
            failed << full_sentences(staff.errors[:base])
          end
        end
      end
      people = attended.map(&:first).uniq
      alerts = people.filter_map { |staff| other_site_alert(staff) } + people.filter_map { |staff| long_shift_alert(staff) }
      flash[:alert] = alerts.join(" ") if alerts.any?
      [ attended, failed ]
    end

    # 出勤を断った理由(Staff#attend_on! の errors[:base])を、文の終わりに「。」を付けて並べる
    def full_sentences(messages)
      messages.map { |message| message.to_s.end_with?("。") ? message.to_s : "#{message}。" }.join(" ")
    end

    # 同じ日にほかの現場でも出勤になっている人の知らせ
    def other_site_alert(staff)
      names = Site.where(id: WorkHistory.unscoped.where(staff:, work_date: Current.work_date).where.not(site_id: Current.site.id).select(:site_id)).pluck(:name)
      "「#{staff.name}」さんは、同じ日に「#{names.join('」「')}」にも出勤になっています。" if names.any?
    end

    # 勤務の合計が長くなる人の知らせ(止めない)
    def long_shift_alert(staff)
      minutes = Staff.long_shift_hours_on(Current.work_date)[staff]
      "「#{staff.name}」さんは、#{helpers.work_day_word}の勤務が合わせて#{helpers.hours_length_label(minutes)}になります。休憩や交代を確かめてください。" if minutes
    end

    # まとめて出勤にし、同じ日にほかの現場でも出勤になっている人がいれば知らせる(attend・attend_previous)
    def attend_all!(staffs)
      WorkHistory.transaction do
        staffs.each { |staff| staff.attend_on!(Current.work_date, nil) }
      end
      elsewhere = WorkHistory.unscoped.where(staff: staffs, work_date: Current.work_date).where.not(site_id: Current.site.id)
        .includes(:staff, :site).map { |work| "「#{work.staff.name}」さん（#{work.site.name}）" }
      flash[:alert] = "同じ日にほかの現場でも出勤になっている人がいます: #{elsewhere.join('、')}" if elsewhere.any?
    end

    # 時間割を作ったあとに出勤にした人を、その場でローテーションに入れる(2026-11-26 作り手の決め)。
    # - その日に時間割があれば、出勤していて、どのローテーションにも入っていない人の行に［時間割に追加］を出す
    #   (来る時刻とローテーションを選んで RotationGroupsController#add_staff へ送る)
    # - 時間割の画面の［スタッフを追加する］から来たとき(add=1)は、上に手順を出し、追加したら時間割の画面(return_to)へ戻る。
    #   ［配置から時間割まで作る］(1日分を作り直す)は出さない
    # - その日にまだ時間割が無い日は、どちらも出さない(今までどおりの出勤登録)
    # - 済んだ日(WorkDay.closed? の先頭)は、出勤の付け忘れを直すだけ。時間割へ足す案内も
    #   ［配置から時間割まで作る］も出さない(出勤を付けたり外したりしても、時間割は作り直さない)
    def load_schedule_additions
      slot_group_ids = work_day_closed? ? [] : ScheduleSlot.where(work_date: Current.work_date).distinct.pluck(:rotation_group_id)
      @add_groups = RotationGroup.where(id: slot_group_ids).order(:name).to_a
      @schedule_exists = @add_groups.any?
      @add_mode = params[:add].present? && @schedule_exists
      @unplaced_ids = @schedule_exists ? Staff.attending_and_unassigned_on(Current.work_date).ids.to_set : Set.new
      @add_return_to = url_from(params[:return_to]).presence || board_rotation_groups_path if @add_mode
    end

    # 編集画面の「NGペア（この現場）」の欄
    def load_ng_pairs
      @ng_pairs = NgPair.involving(@staff).includes(:staff, :ng_staff)
      paired_ids = @ng_pairs.flat_map { |pair| [ pair.staff_id, pair.ng_staff_id ] }
      @ng_candidates = Staff.in_current_site.where.not(id: [ @staff.id, *paired_ids ]).order(:name)
    end

    # 名簿の確認画面(貼り付け・CSV)で、各行が名簿の誰に当たるかを調べておく。
    # 社員番号が誤読・打ち間違いされていると「既存スタッフの更新」のつもりが別人として
    # 新しく登録されてしまうので、社員番号で見つかる人を出す。
    # 次の行は知らせて既定でチェックを外す(二重登録・別の人の上書きを防ぐ):
    # - 名前が無い・長すぎる行、区分が長すぎる行、名前が見出しの言葉(「氏名」など)の行(見出しの行を1人目として読んだかもしれない)
    # - 社員番号で見つかる人の名前が違う行(連番・年齢などの列を社員番号と取り違えたかもしれない)
    # - 貼り付けの中で同じ社員番号・同じ名前が2回目に出てきた行(同じ名前は社員番号が違っても)
    # - 社員番号が無く、同じ会社の名簿に同じ名前の人がいる行(同姓同名の別人なら、付け直せば新しく登録する)
    def load_roster_matches
      employee_numbers = @rows.filter_map { |row| row["employee_number"].presence }
      existing_staffs = Staff.where(employee_number: employee_numbers).index_by(&:employee_number)
      @existing_staff_names_by_employee_number = existing_staffs.transform_values(&:name)
      @row_statuses = paste_row_statuses
      @row_changes = paste_row_changes(existing_staffs)
    end

    # 貼り付けで既にいる人を更新する行の、変わる項目(「区分: アルバイト → 派遣」など)。
    # upsert_from_roster_row! と同じく、空の欄では変えないので出さない
    def paste_row_changes(existing_staffs)
      @rows.each_with_index.map do |row, i|
        staff = existing_staffs[row["employee_number"]]
        next [] unless @row_statuses[i] == :update && staff

        { "氏名" => [ staff.name, row["name"] ], "所属先" => [ staff.branch_name, row["branch_name"] ], "区分" => [ staff.staff_type, row["staff_type"] ] }
          .filter_map do |label, (before, after)|
            after = after.to_s.strip
            "#{label}: #{before.presence || '（なし）'} → #{after}" if after.present? && after != before.to_s
          end
      end
    end

    def paste_row_statuses
      roster_names = Staff.pluck(:name).map { |name| name_key(name) }.to_set
      seen_names = Set.new
      seen_numbers = Set.new
      @rows.map do |row|
        number = row["employee_number"].presence
        key = name_key(row["name"])
        existing_name = number && @existing_staff_names_by_employee_number[number]
        status =
          if key.empty? then :no_name
          elsif StaffPasteParser::HEADER_ROLES.key?(StaffPasteParser.header_key(row["name"])) then :header_like
          elsif [ row["name"], row["branch_name"] ].any? { |value| value.to_s.length > StaffPasteParser::MAX_LENGTH } then :too_long
          elsif row["staff_type"].to_s.length > StaffPasteParser::MAX_TYPE_LENGTH then :type_too_long
          elsif number && seen_numbers.include?(number) then :same_number_in_paste
          elsif seen_names.include?(key) then :same_name_in_paste # 社員番号が違っても、同じ人を2回書いたことが多い
          elsif existing_name then name_key(existing_name) == key ? :update : :number_mismatch
          elsif number then :new
          elsif roster_names.include?(key) then :same_name
          else :new
          end
        seen_names << key unless key.empty?
        seen_numbers << number if number
        status
      end
    end

    def name_key(name) = name.to_s.gsub(/[[:space:]]/, "")

    # 貼り付け・CSV の文字(タブ区切り)を読み、確認画面を出す。列の割り当て(columns[]・header)があればそのとおりに読む
    def render_roster_confirm(text, source:)
      columns = params[:columns].is_a?(Array) ? params[:columns].map(&:to_s) : nil
      remap = columns.present?
      parser = StaffPasteParser.new(text, columns: columns, header: (params[:header] == "1" if remap), csv: source == :csv)
      verb = source == :csv ? "取り込んで" : "貼り付けて"
      if parser.too_long?
        return redirect_to manage_staffs_path, alert: "名簿が長すぎます。何回かに分けて#{verb}ください。"
      elsif parser.too_many?
        return redirect_to manage_staffs_path, alert: "一度に読めるのは#{StaffPasteParser::MAX_ROWS}人までです。何回かに分けて#{verb}ください。"
      elsif parser.blank? || (parser.empty? && !remap)
        empty_message =
          if source == :csv then "名簿のファイルから名前を読み取れませんでした。名前の列があるか、中身が空でないか確かめてください。"
          else "貼り付けた名簿から名前を読み取れませんでした。エクセルの名前の列を選んでコピーし、貼り付けてください。"
          end
        return redirect_to manage_staffs_path, alert: empty_message
      end

      @rows = parser.rows
      @paste_parser = parser
      @roster_text = text
      @source = source
      load_roster_matches
      render :roster_confirm
    end

    # 確認画面でチェックの付いた行を、スタッフ台帳に入れる。[登録した人数, 上限で出勤にできなかった人数, 登録できなかった行]
    # 社員番号が空の行も新しく登録する。
    # 長すぎるなどで登録できない行があっても、その行だけ飛ばしてほかの行は登録する
    def save_roster_rows
      rows = params.fetch(:rows, {}).values
      count = 0
      skipped = 0
      failures = []

      ActiveRecord::Base.transaction do
        rows.each do |row|
          next unless row[:include] == "1"

          staff = save_roster_row(row, failures:)
          count += 1 if staff
          skipped += 1 if staff&.attendance_skipped
        end
      end
      [ count, skipped, failures ]
    end

    # 1行分を登録する。登録できなかった行は failures に「名前: 理由」を足して nil を返す
    def save_roster_row(row, failures:)
      ActiveRecord::Base.transaction(requires_new: true) do
        Staff.upsert_from_roster_row!(
          employee_number: row[:employee_number],
          name: row[:name],
          branch_name: row[:branch_name],
          name_kana: row[:name_kana].presence,
          attend: attend_param?,
          without_number: true,
          staff_type: row[:staff_type].to_s.strip.presence,
          default_staff_type: params[:default_staff_type].to_s.strip.presence
        )
      end
    rescue ActiveRecord::RecordInvalid => e
      failures << "#{(row[:name].to_s.strip.presence || row[:employee_number]).to_s.truncate(20)}: #{e.record.errors.full_messages.first}"
      nil
    end

    # 確認画面の「この日の出勤にもする」。チェック欄が無い(古い画面から送られた)ときは出勤にする
    # 勤務を分けた現場では、どの勤務か分からないので出勤にしない(出勤登録の画面で勤務ごとに付ける)
    def attend_param? = params[:attend] != "0" && !split_site?

    def attendance_skipped_message(skipped)
      "#{skipped}人は名簿にだけ入れ、出勤にはしていません。#{AttendanceLimit.new.message}"
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_staff
      @staff = Staff.in_current_site.find(params.expect(:id))
    end

    # Only allow a list of trusted parameters through.
    # 社員番号が会社の名簿にすでにある人(ほかの現場で登録済みの人)を新規登録しようとしたとき。
    # 氏名も同じなら同じ人としてこの現場に加え、フォームの備考・評価をこの現場の分として保存する。
    # 氏名が違うときは打ち間違いかもしれないので加えず、名簿の人を見せて選んでもらう
    def handle_roster_match
      existing = @staff.employee_number.presence && Staff.find_by(employee_number: @staff.employee_number)
      return false unless existing

      if existing.in_current_site?
        @staff.errors.add(:base, "社員番号「#{existing.employee_number}」の「#{existing.name}」さんは、この現場にすでに登録されています。")
      elsif same_name?(existing.name, @staff.name)
        existing.join_current_site!
        site_params = staff_params.slice(:notes, :grade_override).compact_blank
        if site_params.blank? || existing.update(site_params)
          redirect_to manage_staffs_path, notice: "「#{existing.name}」さんはほかの現場で登録済みだったので、会社の名簿からこの現場に加えました。"
          return true
        end

        @staff.errors.add(:base, "「#{existing.name}」さんをこの現場に加えましたが、備考・評価は保存できませんでした（#{existing.errors.full_messages.join('、')}）。")
      else
        @roster_match = existing
        @staff.errors.add(:base, "社員番号「#{existing.employee_number}」は、会社の名簿ではすでに「#{existing.name}」さんです。")
      end

      render :new, status: :unprocessable_content
      true
    end

    def same_name?(a, b) = a.to_s.gsub(/[[:space:]]/, "") == b.to_s.gsub(/[[:space:]]/, "")

    def staff_params
      @staff_params ||= add_new_qualifications(
        params.expect(staff: [ :employee_number, :name, :name_kana, :staff_type, :branch_name, :grade_override, :notes, :new_qualification_names,
                               qualification_ids: [] ])
      )
    end

    # 「ほかの資格を足す」に入れた名前の資格(今ある資格か、その場で登録した資格)を、持っている資格に足す。
    # 資格の印の欄が無い(まだ資格が1つも無い)ときは、今持っている資格に足す
    def add_new_qualifications(permitted)
      names = Qualification.named_list(permitted[:new_qualification_names])
      return permitted if names.empty?

      saved, failed = names.partition(&:persisted?)
      @qualification_errors = failed.map { |q| "資格「#{q.name}」を登録できませんでした（#{q.errors.full_messages.to_sentence}）" }
      base_ids = permitted.key?(:qualification_ids) ? permitted[:qualification_ids] : (@staff&.qualification_ids || [])
      permitted[:qualification_ids] = (Array(base_ids).compact_blank.map(&:to_i) + saved.map(&:id)).uniq
      permitted
    end

    # スタッフを保存し、どこにも付いていない資格を消す(Qualification の先頭)。
    # その場で登録できなかった資格(見本の上限など)があれば、保存せずに理由を出す
    def save_staff
      staff_params
      saved = @qualification_errors.blank? && yield
      @qualification_errors&.each { |message| @staff.errors.add(:base, message) }
      Qualification.prune_unused!
      saved
    end
end
