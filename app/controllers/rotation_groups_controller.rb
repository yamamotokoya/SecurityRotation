class RotationGroupsController < ApplicationController
  # 勤務を分けた現場は、勤務のタブで今の勤務(Current.site_shift)を決める。ローテーションを開いた・動かしたときは、
  # そのローテーションの勤務にそろえる(set_rotation_group)
  include ShiftScoped
  # 済んだ日の時間割は見るだけ(WorkDay.closed? の先頭)。ローテーションの設定(時刻・交代の間隔・ローテーション順)の
  # 保存はできるが、済んだ日の時間割は作り直さない(regenerate_schedule)
  refuse_on_closed_day only: %i[generate_schedule generate_by_code update_time_slot add_staff swap_staff_schedules]
  before_action :set_rotation_group, only: %i[show edit update destroy generate_schedule update_time_slot add_staff swap_staff_schedules edit_sequence update_sequence]

  # 時間割のコマを変える操作は、変更の記録に残す(ScheduleChangeRecording)
  include ScheduleChangeRecording
  # D(要注意)の人を手動で重要な配置場所のコマに入れたときの知らせ(1日の入れ替え)
  include CautionPlacementAlert
  # 時間割の表を、配置の画面と同じ順に並べる
  include RotationDisplayOrder
  # 見本(DemoSite の先頭)で初めて時間割を作ったら、/numbers の「見本で時間割を作った」に1人足す
  include DemoScheduleCounting
  count_demo_first_schedule_on only: %i[generate_schedule generate_by_code]
  record_schedule_changes(only: :generate_schedule, always: true) { "ローテーション「#{@rotation_group.name}」の時間割の作成" }
  record_schedule_changes(only: :generate_by_code, always: true) { "時間割の一括作成" }
  record_schedule_changes(only: :update_time_slot) { "ローテーション「#{@rotation_group.name}」のコマの交代時間の変更" }
  record_schedule_changes(only: :update_sequence) { "ローテーション「#{@rotation_group.name}」のローテーション順の変更" }
  record_schedule_changes(only: :swap_staff_schedules) { "2人の担当を丸ごと入れ替え" }
  record_schedule_changes(only: :add_staff) { "ローテーション「#{@rotation_group.name}」にスタッフを追加" }
  # 交代ありの配置(single_post)の編集は、時刻と交代の間隔だけを変える
  record_schedule_changes(only: :update) do
    @rotation_group.multi_post? ? "ローテーション「#{@rotation_group.name}」の変更" : "「#{@rotation_group.name}」の交代時間・始業・終業の変更"
  end
  record_schedule_changes(only: :destroy) { "ローテーション「#{@rotation_group.name}」の削除" }

  # ★ 修正: 交代ありの配置・固定配置のポストにも内部管理用に専用のRotationGroupが
  # 自動的に作られるが、これらはユーザーが「グループ」として意識して管理する
  # 対象ではない(配置場所一覧の方で個別に管理する)。一覧には本来の循環
  # グループ(multi_post)だけを表示する。
  def index
    @rotation_groups = RotationGroup.multi_post.order(:name)
  end

  def show
    @board = build_board(@rotation_group)
    @rest_summary = RestSummary.new(Current.work_date)
    @ng_pairs_json = ng_pairs_json
    @unassigned_staffs = Staff.attending_and_unassigned_on(Current.work_date)
  end

  # ★ 追加：全グループの時間割マトリクスを1画面にまとめて表示する
  # 「配置の画面 → 一括生成」の遷移先。グループごとに個別のページを
  # 見に行かなくても、その場で全体を確認できるようにするため。
  #
  # ★ 修正：時間割作成後に新しく配置場所を登録すると、その場所専用の
  # RotationGroupが(担当ポストの同期処理により)即座に作られるが、本日
  # 「必要」にトグルして一括生成をかけ直すまでは時間割が存在しない。
  # このグループもそのまま一覧に出してしまうと「時間割データがまだ
  # ありません」という空のカードが並んでしまう。本日必要なポストを
  # 1つも含まないグループはこの画面には出さない
  # (rotation_groups#index の方はグループ管理用なので引き続き全件出す)。
  # 表の見せ方は「人ごと」が基本(1人の1日を縦に読む。編集もこちら)。人ごとの表で配置場所の名前を押すと、
  # その配置場所だけの時間割(?post_id=。縦に時刻・その配置場所に入る人。見るだけ)を出す。
  # 班ごとの「場所ごと」の表は ?view=place で開ける(画面に切り替えのボタンは出さない。班長の声:「場所ごとの表は要らないかも」)
  BOARD_VIEWS = %w[person place].freeze

  def board
    @view = params[:view] == "place" ? "place" : "person"
    @post = Post.find_by(id: params[:post_id]) if @view == "person" && params[:post_id].present?
    active_post_ids = Post.active_on(Current.work_date).ids
    active_group_ids = RotationGroupPost.where(post_id: active_post_ids).distinct.pluck(:rotation_group_id)
    # ★ 追加: 過去の日付では「必要」設定が変わっていても、その日に実際に
    # 作成済みの時間割があるグループは表示する
    active_group_ids |= ScheduleSlot.where(work_date: Current.work_date).distinct.pluck(:rotation_group_id)
    groups = sort_groups_like_rotation(RotationGroup.where(id: active_group_ids).order(:name).to_a, Current.work_date)
    @boards = groups.map { |group| build_board(group) }
    @rest_summary = RestSummary.new(Current.work_date)
    @unshared_groups = SharedReliefScheduler.unshared_groups(@boards.map { |board| board[:rotation_group] }, Current.work_date)
    @day_notes = DayNote.where(work_date: Current.work_date).order(:created_at)
    @ng_pairs_json = ng_pairs_json
    @unassigned_staffs = Staff.attending_and_unassigned_on(Current.work_date)
  end

  # ★ 追加：時間割画面の「未配属の出勤メンバー」欄からドラッグ&ドロップで
  # このグループへ加入させる。その場で時間割も作り直す。
  # 当日の朝に足した人は、来た時刻(arrival。選ばなければ今の時刻)から後だけ組み直し、前のコマは変えない
  # (ROADMAP 2-14 の3。決まりは RotationScheduleGenerator の先頭の「来た時刻から後だけ組み直す」)
  # 未配属の出勤の人をローテーションに入れる。入り口は2つ:
  # - 時間割の表へのドラッグ(drag_controller.js)… JSON で答え、画面が読み直す
  # - 「どのローテーションにも入っていない出勤の人」の欄の［入れる］ボタン(ふつうのフォーム)… return_to が付く。
  #   知らせもエラーも上の帯(flash)に出して、その画面へ戻す
  def add_staff
    # 入れられるのは、この現場に出勤していて、まだどのローテーションにも入っていない人だけ
    staff = Staff.attending_and_unassigned_on(Current.work_date).find_by(id: params[:staff_id])
    unless staff
      if Staff.in_current_site.exists?(id: params[:staff_id])
        add_staff_refused("#{helpers.work_day_word}出勤していて、どのローテーションにも入っていない人だけ入れられます。")
      else
        add_staff_refused("スタッフが見つかりません。", status: :not_found)
      end
      return
    end

    # 出勤が上限を超えた日に、まだ時間割の無い班へ入れると時間割を一から作ることになるので止める。
    # すでに時間割のある班への出し入れは、時間割の見直しなので止めない(AttendanceLimit の先頭)
    limit = AttendanceLimit.new
    if limit.exceeded? && !@rotation_group.slots_on(Current.work_date).exists?
      message = limit.exceeded_message("作成")
      flash[:alert] = message
      flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
      # 案内は読み直したあとのフラッシュで1回だけ出す(画面の側は plan_guide があれば alert を出さない)
      add_staff_refused(message, plan_guide: AttendanceLimit::PLAN_GUIDE)
      return
    end

    # 時間割がもうあれば(休憩回しを共有するまとまりのどれかに)、来た時刻から後だけ組み直す。
    # まだ無ければ1日分を作り、来る時刻を選んでいればその時刻から入れる(RotationScheduleGenerator.planned_arrival)
    scheduled = RotationScheduleGenerator.scheduled_on?(@rotation_group, Current.work_date)
    arrival = if scheduled
      RotationScheduleGenerator.arrival(@rotation_group, Current.work_date, at: params[:arrival])
    else
      RotationScheduleGenerator.planned_arrival(@rotation_group, Current.work_date, at: params[:arrival])
    end
    return add_staff_refused(arrival.error) if arrival.error

    from_minute = arrival.minute if scheduled
    # 作り直せなかったとき・足した人の入れるコマが1つも無いときは、足す前に戻して案内する
    # (黙ってローテーションから外れたり、来る時刻が消えたりしないように)
    failure = nil
    ScheduleSlot.transaction do
      # 来た時刻はメンバーの行に残し、あとの作り直しでも守る(RotationGroupStaff の先頭)
      @rotation_group.add_staff_on!(Current.work_date, staff, arrival_minute: arrival.minute)
      unless RotationScheduleGenerator.new(@rotation_group, assignments: Current.work_day.assignments, from_minute:).call
        failure = "時間割の作り直しに失敗しました。"
        raise ActiveRecord::Rollback
      end
      unless ScheduleSlot.where(work_date: Current.work_date, staff_id: staff.id).exists?
        failure = "この時刻からは入れるコマがありません。"
        raise ActiveRecord::Rollback
      end
    end
    return add_staff_refused(failure) if failure

    # 画面は読み直すので、知らせは上の帯に出す
    flash[:notice] = add_staff_notice(staff, from_minute, arrival.minute)
    if add_staff_from_form?
      redirect_to add_staff_return_path, status: :see_other
    else
      render json: { status: "success" }
    end
  end

  # 名前(場所ごとの表の「このローテーションの人」・人ごとの表の列の見出し)を2人押すか、名前をドラッグして重ねると、
  # 2人のその日の担当を丸ごと入れ替える。staff_a はこのローテーション、staff_b は target_group_id のローテーション
  # (省略時は同じ)の人。ローテーションをまたいでもよい(休憩回しの人と交代ありの配置の人など)。中身は StaffDaySwap
  def swap_staff_schedules
    target_group = params[:target_group_id].present? ? RotationGroup.find(params[:target_group_id]) : @rotation_group
    staff_ids = [ params[:staff_a_id], params[:staff_b_id] ].map(&:to_i)
    caution_before = caution_duty_marks(staff_ids, Current.work_date)
    StaffDaySwap.new(date: Current.work_date, staff_a_id: params[:staff_a_id], group_a: @rotation_group,
                     staff_b_id: params[:staff_b_id], group_b: target_group).call
    # D(要注意)の人が、入れ替えで重要な配置場所のコマに入ったら知らせる(画面は読み直すので flash に入れる)
    add_caution_alert(caution_duty_messages(caution_before, staff_ids, Current.work_date))

    render json: { status: "success" }
  rescue StaffDaySwap::Error, ActiveRecord::RecordInvalid => e
    render json: { status: "error", message: e.message }, status: :unprocessable_entity
  end

  # 循環グループの作成・編集。交代ありの配置場所を2カ所以上選んで組み合わせる。
  # 交代ありの配置の専用グループ(single_post)も同じ編集画面で、時刻と交代の間隔だけを変える
  # (名前と回る配置場所は配置場所の画面で決まるので出さない)。
  # 以前の「時間割の設定」(edit_settings)は、やることが被るので 2026-11-27 にこの画面へまとめた
  # 配置場所の登録・編集の画面で選んだ配置場所(post_ids)があれば、最初からチェックを入れ、
  # 名前も配置場所の名前をつないだものにしておく(posts/manage の［選んだ配置場所でローテーションを作る］。2026-11-28)
  def new
    # 時刻は現場の始業・終業から始める(Site の先頭)
    @rotation_group = RotationGroup.new(rotation_type: "multi_post", start_time: Current.site.default_start_time,
                                        end_time: Current.site.default_end_time, slot_duration_minutes: 30)
    picked = picked_cycle_posts
    if (params.key?(:post_ids) || params[:from] == "manage") && picked.size < RotationGroup::MIN_CYCLE_POSTS
      redirect_to manage_posts_path(anchor: "make-rotation"),
                  alert: "ローテーションにする配置場所を、#{RotationGroup::MIN_CYCLE_POSTS}カ所以上選んでください。"
      return
    end
    if picked.any?
      @rotation_group.chosen_posts = picked
      @rotation_group.name = picked.map(&:name).join("・")
    end
    load_cycle_post_choices
  end

  def edit
    load_cycle_post_choices if @rotation_group.multi_post?
  end

  def create
    @rotation_group = RotationGroup.new(cycle_params.merge(rotation_type: "multi_post"))
    save_cycle(:new, "ローテーション「%s」を作りました。")
  end

  def update
    return update_times unless @rotation_group.multi_post?

    @shift_hours_alert = shift_hours_ignored_alert
    @rotation_group.assign_attributes(cycle_params)
    save_cycle(:edit, "ローテーション「%s」を更新しました。")
  end

  def destroy
    RotationGroup.transaction do
      disband_member_posts!(@rotation_group)
      # 勤務を分けた現場では、ほかの勤務の写しと元も一緒に消す(写しはアプリが作るもので、利用者には1つのローテーションに見える)
      targets = Current.site.split_shifts? ? RotationGroup.across_shifts.where(name: @rotation_group.name).to_a : [ @rotation_group ]
      targets.each(&:destroy)
    end
    redirect_to rotation_groups_url, notice: "ローテーションを削除しました。担当していた配置場所は交代ありの配置に戻しました。"
  end

  # 班ごとの時間割の作成。出勤が上限を超えた日(無料プランで、お試し中に上限を超えて出勤にしていた日など)は、
  # 一括生成(generate_by_code)・自動配置と同じ知らせで止める。
  # 設定の変更のあとの作り直し(regenerate_schedule)は、すでにある時間割の見直しなので止めない
  def generate_schedule
    limit = AttendanceLimit.new
    if limit.exceeded?
      return redirect_to rotation_path, alert: limit.exceeded_message("作成"), flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    if params[:rotation_type].present?
      @rotation_group.update!(rotation_type: params[:rotation_type])
    end

    assignments = Current.work_day.assignments
    generator = RotationScheduleGenerator.new(@rotation_group, assignments: assignments)

    if generator.call
      redirect_to @rotation_group, notice: "配置ルールに基づいて1日の時間割を作成しました。"
    else
      redirect_to @rotation_group, alert: "時間割の作成に失敗しました。"
    end
  end

  # 配置の画面からの一括生成。配置場所を rotation_group_code（無い場合は
  # ポスト単位）ごとにグループ分けし、コードごとに独立した RotationGroup へ
  # それぞれ時間割を作成する。既存の同名グループがあれば、その時間設定
  # （交代時間・始業/終業時刻）は維持したまま中身だけ作り直す。
  def generate_by_code
    limit = AttendanceLimit.new
    if limit.exceeded?
      return redirect_to rotation_path, alert: limit.exceeded_message("作成"), flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    results = RotationScheduleGenerator.call_grouped_by_code(assignments: Current.work_day.assignments,
                                                             standby: Current.work_day.standby_groups)

    if results.empty?
      redirect_to rotation_path, alert: "配置場所またはスタッフが登録されていないため、時間割を作成できませんでした。"
      return
    end
    # 今の配置で作り直したので、「時間割が前の配置のまま」の印は消す(WorkDay の先頭)
    Current.work_day.update!(schedule_outdated: false)

    failed = results.reject { |r| r[:success] }
    if failed.empty?
      # 作れたことは時間割の画面が出ることで分かるので、一番上の「作成しました」の知らせは出さない(2026-11-28 作り手の声)
      redirect_to board_rotation_groups_path
    else
      names = failed.map { |r| r[:group]&.name }.compact.join("、")
      redirect_to board_rotation_groups_path, alert: "一部のローテーションで時間割の作成に失敗しました: #{names}"
    end
  end

  # 時間割の特定のコマ（開始時刻）だけ交代時間を変更する。
  # 例外ルール（RotationGroupTimeRule）として保存し、それ以外の時間帯は
  # 基本の交代時間のまま、以降のコマは自動的に時間がズレて再計算される。
  def update_time_slot
    # ★ 追加：全グループ時間割画面(board)から編集した場合は、そちらへ戻す
    redirect_target = url_from(params[:return_to]) || @rotation_group

    new_duration = params[:slot_duration_minutes].to_i
    # 列の見出しの時刻(「02:00」か夜勤の翌日の「翌02:00」)。交代時間の例外ルールは班の定義なので時刻だけで持つ
    start_time, next_day = ShiftClock.parse(params[:start_time])

    if start_time.nil? || new_duration <= 0
      redirect_to redirect_target, alert: "交代時間の指定が正しくありません。"
      return
    end
    if new_duration < RotationGroup::MIN_SLOT_MINUTES
      redirect_to redirect_target, alert: "交代の間隔は#{RotationGroup::MIN_SLOT_MINUTES}分以上にしてください。"
      return
    end

    existing_rule = @rotation_group.rotation_group_time_rules.detect do |rule|
      rule.start_time.strftime("%H:%M") == start_time.strftime("%H:%M")
    end

    if new_duration == @rotation_group.slot_duration_minutes
      # 基本の交代時間と同じ値に戻した場合は、例外ルールを削除して基本設定に戻す
      # ★ 修正: existing_rule.destroy! だと @rotation_group.rotation_group_time_rules
      # の読み込み済みキャッシュ(このアクション冒頭のdetectで既にロード済み)から
      # 削除済みレコードが取り除かれず、直後のregenerate_scheduleが「もう存在しない
      # はずの例外ルール」を使い続けてしまう(以降のコマの時間がズレて表示が消える
      # 不具合の原因だった)。association経由のdestroyならキャッシュも同期される。
      @rotation_group.rotation_group_time_rules.destroy(existing_rule) if existing_rule
    else
      end_time = start_time + new_duration.minutes
      if existing_rule
        existing_rule.update!(slot_duration_minutes: new_duration, end_time: end_time)
      else
        @rotation_group.rotation_group_time_rules.create!(
          start_time: start_time,
          end_time: end_time,
          slot_duration_minutes: new_duration
        )
      end
    end

    label = "#{ShiftClock.label(ShiftClock.with_next_day(start_time, next_day))}〜のコマ"
    case regenerate_schedule
    when false
      redirect_to redirect_target, alert: "#{label}を#{new_duration}分交代に変更しましたが、時間割の再作成に失敗しました。"
    else
      redirect_to redirect_target, notice: "#{label}を#{new_duration}分交代に変更し、時間割に反映しました。"
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to redirect_target, alert: "交代時間の変更に失敗しました: #{e.message}"
  end

  # ★ 追加: 循環の並び順（「ポストA→ポストB→休憩→ポストC」のように、休憩を
  # 好きな位置に挟んだ巡回順）を編集する画面。
  def edit_sequence
    @sequence_items = @rotation_group.normalized_sequence_items
    @posts_by_id = @rotation_group.candidate_posts.index_by(&:id)
  end

  def update_sequence
    redirect_target = url_from(params[:return_to]) || @rotation_group

    @rotation_group.sequence_items = parse_sequence_params(params[:sequence_items])

    if @rotation_group.save
      case regenerate_schedule
      when false
        redirect_to redirect_target, alert: "ローテーション順は更新しましたが、時間割の再作成に失敗しました。"
      when :closed
        redirect_to redirect_target, notice: "ローテーション順を更新しました。#{closed_day_kept_note}"
      else
        redirect_to redirect_target, notice: "ローテーション順を更新しました。"
      end
    else
      @sequence_items = @rotation_group.normalized_sequence_items
      @posts_by_id = @rotation_group.candidate_posts.index_by(&:id)
      render :edit_sequence, status: :unprocessable_entity
    end
  end

  private

  # フォームから送られてくる並び順（<li>内のhidden inputがDOM順のまま
  # 送信される）を、rotation_sequenceに保存するJSON配列の形に変換する。
  # 例: ["post_3", "rest", "post_5"]
  #  -> [{"type"=>"post","post_id"=>3}, {"type"=>"rest"}, {"type"=>"post","post_id"=>5}]
  def parse_sequence_params(raw_entries)
    Array(raw_entries).filter_map do |entry|
      if entry == "rest"
        { "type" => "rest" }
      elsif entry.to_s.start_with?("post_")
        post_id = entry.delete_prefix("post_").to_i
        { "type" => "post", "post_id" => post_id } if post_id.positive?
      end
    end
  end

  # ★ 追加：グループを削除しても担当ポスト自身の rotation_type /
  # rotation_group_code はそのままだったため、次に一括生成やポスト編集で
  # 同期が走った瞬間に同名のグループが復活してしまい、「削除したのに
  # 配置の画面にまだ残っている・また時間割が作られる」ように見える
  # 不具合があった。削除前に、担当していた各ポストを交代ありの配置へ戻して
  # (このグループとの紐付けを切って)から削除する。
  def disband_member_posts!(rotation_group)
    # ★ 修正: 担当ポストとしてリンクされていなくても、このパターンを現在
    # 選択中のポストは交代ありの配置に戻す(残すと次の一括生成でグループが復活する)
    posts = rotation_group.posts.to_a
    if rotation_group.multi_post?
      posts |= Post.where(rotation_type: "multi_post", rotation_group_code: rotation_group.name).to_a
    end

    # 勤務を分けた現場では、元と全部の勤務に、勤務の時刻の交代ありの配置を作る(PostGroupMembership.each_shift)
    posts.each do |post|
      post.update!(rotation_type: "single_post")
      PostGroupMembership.each_shift { RotationGroup.for_post!(post, solo: true) }
    end
  end

  # 交代ありの配置(single_post)の編集: 時刻と交代の間隔だけを保存し、時間割があれば作り直す
  # 勤務を分けた現場の写しは、時刻が勤務の時刻(RotationGroup の先頭の「勤務の写し」)なので、変えるのは交代の間隔だけ
  def update_times
    was_overnight = @rotation_group.crosses_midnight?
    ignored = shift_hours_ignored_alert
    if @rotation_group.update(rotation_group_settings_params)
      name = @rotation_group.name
      what = @rotation_group.site_shift_id ? "交代の間隔" : "時間"
      notice = case regenerate_schedule
      when true    then "「#{name}」の#{what}を更新し、時間割に反映しました。"
      when false   then "「#{name}」の#{what}は更新しましたが、時間割の作り直しに失敗しました。"
      when :closed then "「#{name}」の#{what}を更新しました。#{closed_day_kept_note}"
      else              "「#{name}」の#{what}を更新しました。"
      end

      alert = [ ignored, (overnight_alert(@rotation_group) unless was_overnight) ].compact.join.presence
      redirect_to url_from(params[:return_to]) || @rotation_group, notice: notice, alert: alert
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # 選んだ配置場所をこの循環グループに入れ、外した配置場所は交代ありの配置に戻す。
  # 名前を変えたときも、配置場所側のグループ名をここで揃える。
  # 時間割は、入っている配置場所ごとの PostGroupMembership.sync! が作り直す(名前・配置場所だけを変えたときも)。
  # 保存のあとはその日の時間割があるかで「反映しました」を出し、return_to があれば元の画面へ戻す
  def save_cycle(form, notice)
    old_name = @rotation_group.name_in_database
    was_overnight = @rotation_group.persisted? &&
      RotationGroup.new(start_time: @rotation_group.start_time_in_database, end_time: @rotation_group.end_time_in_database).crosses_midnight?
    @rotation_group.chosen_posts = Post.where(id: Array(params.dig(:rotation_group, :post_ids)).compact_blank).to_a
    members_before = old_name ? Post.where(rotation_type: "multi_post", rotation_group_code: old_name).to_a : []

    skipped = []
    saved = RotationGroup.transaction do
      next false unless @rotation_group.save

      (members_before - @rotation_group.chosen_posts).each do |post|
        post.update!(rotation_type: "single_post")
        skipped |= PostGroupMembership.sync!(post)
      end
      @rotation_group.chosen_posts.each do |post|
        post.update!(rotation_type: "multi_post", rotation_group_code: @rotation_group.name)
        skipped |= PostGroupMembership.sync!(post)
      end
      true
    end

    if saved
      # 基本のローテーションにした・基本のローテーションに配置場所を入れたときは、もう決めた日のうち
      # 今日以降の日にも「必要」で足す(PostActivation の先頭の「あとで基本にしたとき」)
      if @rotation_group.base_rotation?
        added = @rotation_group.saved_change_to_base_rotation? ? @rotation_group.chosen_posts : @rotation_group.chosen_posts - members_before
        PostActivation.add_base_posts_to_decided_days!(added.map(&:id))
      end
      alerts = [ @shift_hours_alert, (overnight_alert(@rotation_group) unless was_overnight) ]
      # 出勤が上限を超えた日に、時間割を一から作らなかった班(PostGroupMembership の先頭)
      if skipped.any?
        alerts << "ローテーション「#{skipped.join('」「')}」の時間割は作っていません。#{AttendanceLimit.new.exceeded_message('作成')}"
        flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
      end
      message = format(notice, @rotation_group.name)
      if form == :edit && @rotation_group.slots_on(Current.work_date).exists?
        message = work_day_closed? ? message + closed_day_kept_note : message.sub("を更新しました。", "を更新し、時間割に反映しました。")
      end
      redirect_to url_from(params[:return_to]) || rotation_groups_path, notice: message, alert: alerts.compact.join.presence
    else
      load_cycle_post_choices
      render form, status: :unprocessable_entity
    end
  end

  # 循環グループに入れられる配置場所: 交代ありの配置場所と、このグループに入っている配置場所。
  # ほかの循環グループに入っている配置場所は、どこで使っているかを出して選べないようにする
  # 配置場所の登録・編集の画面で選んだ、まだどのローテーションにも入っていない交代ありの配置場所(並びは選んだ画面と同じ名前の順)
  def picked_cycle_posts
    ids = Array(params[:post_ids]).map(&:to_i).reject(&:zero?)
    return [] if ids.empty?

    Post.where(id: ids, rotation_type: %w[single_post multi_post]).order(:name).reject(&:in_cycle?)
  end

  def load_cycle_post_choices
    own_name = @rotation_group.name_in_database
    posts = Post.where(rotation_type: %w[single_post multi_post]).order(:name).to_a
    # 並び: このグループに入っている配置場所 → どのグループにも入っていない配置場所(選びやすいように) →
    # ほかのグループで使っている配置場所(選べない)。それぞれの中は名前の順
    rank = ->(post) { (own_name && post.in_cycle? && post.rotation_group_code == own_name) ? 0 : (post.in_cycle? ? 2 : 1) }
    @cycle_posts = posts.sort_by.with_index { |post, i| [ rank.(post), i ] }
    @chosen_post_ids = (@rotation_group.chosen_posts ||
      @cycle_posts.select { |post| own_name && post.rotation_group_code == own_name }).map(&:id)
  end

  # 終業が始業以前(日をまたぐ)の設定は夜勤として時間割を作る(決まりは ShiftClock の先頭)。
  # 打ち間違い(17:00〜08:00 など)に気付けるよう、新しく日をまたぐ設定になったときは注意の知らせを出す
  # (すでに夜勤の班の設定を保存し直したときは出さない)
  def overnight_alert(rotation_group)
    return unless rotation_group.crosses_midnight?

    note =
      if rotation_group.full_day?
        "開始時刻と終了時刻が同じなので、#{rotation_group.hours_label}の勤務として時間割を作ります。"
      else
        "終了時刻が開始時刻より前なので、#{rotation_group.hours_label}（翌日の#{rotation_group.end_time.strftime('%-H:%M')}まで・夜勤）として時間割を作ります。"
      end
    "#{note}日付は始まった日の時間割になります。打ち間違いでないか確かめてください。"
  end

  # ★ 追加：1グループぶんの時間割マトリクス表示に必要なデータをまとめて構築する
  # (show / board 両方から使う)
  #
  # ★ 修正: コマは編集中の日付(date)の分だけを表示する。配置場所の行は、
  # 現在の担当ポストに加えて「その日のコマに載っている配置場所」も含める
  # (過去の日付を見たとき、その後グループから外れた配置場所のコマが
  # 表示から漏れないようにするため)。
  def build_board(rotation_group, date = Current.work_date)
    # 夜勤の班は翌日のコマ(翌02:00 など)が後ろに来るよう、勤務日の中の時刻で並べる(ShiftClock の先頭)
    schedule_slots = rotation_group.slots_on(date).includes(:staff, :post).order(:start_time, :id).to_a
                                   .sort_by.with_index { |slot, i| [ slot.start_minute, i ] }
    posts = (rotation_group.posts.to_a + schedule_slots.filter_map(&:post)).uniq

    generator = RotationScheduleGenerator.new(rotation_group)
    # 列の時刻は「22:00」「翌02:00」の形(夜勤の翌日は「翌」付き。ShiftClock の先頭)。
    # 表示にも、コマとの突き合わせにも、フォームで送る値にもこの形を使う
    time_slots = generator.time_slots.map do |s_time, e_time|
      [ ShiftClock.label(ShiftClock.slot_minute(s_time)), ShiftClock.label(ShiftClock.slot_minute(e_time)) ]
    end

    # 【重要】 group_by にすることで、同じポスト・同じ時間に複数人が入っていても潰れずに全員保持します
    slot_map = schedule_slots.group_by { |s| [ s.post_id, s.start_label ] }

    { rotation_group: rotation_group, posts: posts, schedule_slots: schedule_slots, time_slots: time_slots, slot_map: slot_map,
      cross_day_warnings: CrossDayOverlap.warnings(rotation_group, date, slots: schedule_slots) }
  end

  # ★ 修正：以前は NgPair.pluck(:ng_staff_id, :staff_id) で [ [ng_id, id], ... ] という
  # 配列を渡していたが、JS側(drag_controller.js)は { a:, b:, reason: } 形式を期待しており
  # 噛み合っていなかった(=NGペア警告が常に出ない状態だった)。配置の画面(RotationsController)
  # と同じ形式に合わせる。
  def ng_pairs_json
    NgPair.all.map { |p| { a: p.staff_id, b: p.ng_staff_id, reason: p.reason } }.to_json
  end

  # 時間割にすでにコマが作成済みの場合のみ、現在の基本設定で作り直す。
  # 戻り値: 再作成した場合は成功可否(true/false)、そもそも未作成の場合は nil
  # 出勤の上限(AttendanceLimit)では止めない: 新しく作るのではなく、すでにある時間割の見直しなので(generate_schedule の先頭)
  # 済んだ日(WorkDay.closed? の先頭)は、時間割があっても作り直さず :closed を返す(設定の保存だけにする)
  def regenerate_schedule
    return nil unless @rotation_group.slots_on(Current.work_date).exists?
    return :closed if work_day_closed?

    RotationScheduleGenerator.new(@rotation_group, assignments: Current.work_day.assignments).call
  end

  # 済んだ日に設定を保存したときの一言(その日の時間割は作り直していない)
  def closed_day_kept_note = "済んだ日（#{Current.work_date.month}月#{Current.work_date.day}日）の時間割は作り直していません。"

  def set_rotation_group
    # ［入れる］ボタンのフォームは、選んだローテーションを rotation_group_id で送る(add_staff_to_rotation_groups_path)
    group_id = params[:id] || params[:rotation_group_id]
    if group_id.blank? && action_name == "add_staff"
      redirect_to url_from(params[:back_to]) || add_staff_return_path, alert: "入れるローテーションを選んでください。", status: :see_other
      return
    end
    # 勤務を分けた現場では、ほかの勤務のタブを開いたあとでも、押した表のローテーションで動くよう、勤務をまたいで探す
    @rotation_group = (site_shifts.any? ? RotationGroup.across_shifts : RotationGroup).find(group_id)
    follow_group_shift(@rotation_group)
  end

  # ［入れる］ボタン(ふつうのフォーム)から来たか。ドラッグは JSON で送り、return_to を付けない
  def add_staff_from_form? = params[:return_to].present?

  def add_staff_return_path = url_from(params[:return_to]) || @rotation_group || board_rotation_groups_path

  # 入れられなかったときの答え。フォームからなら帯(flash)に出して元の画面へ戻し、ドラッグなら JSON で返す。
  # 出勤登録の画面の［追加する］(back_to が付く)は、入れられなかったら出勤登録の画面へ戻して選び直してもらう
  def add_staff_refused(message, status: :unprocessable_entity, plan_guide: nil)
    if add_staff_from_form?
      flash[:alert] = "ローテーションに入れられませんでした。#{message}"
      redirect_to url_from(params[:back_to]) || add_staff_return_path, status: :see_other
    else
      render json: { status: "error", message:, plan_guide: }.compact, status:
    end
  end

  # ローテーションに人を足したときの知らせ(来た時刻から後だけ組み直したか、1日分を作り直したか)
  def add_staff_notice(staff, from_minute, arrival_minute)
    added = "「#{staff.name}」さんをローテーション「#{@rotation_group.name}」に入れ"
    return "#{added}、#{ShiftClock.label(from_minute)}から後の時間割を組み直しました（それより前は変えていません）。" if from_minute
    return "#{added}、時間割を作りました（#{ShiftClock.label(arrival_minute)}から入ります）。" if arrival_minute

    "#{added}、時間割を作り直しました。"
  end

  # 班の回り方(rotation_style)は画面から選ばない(いつも rotate。「配置場所は固定」は 2026-11-21 に画面から外した)。
  # 勤務の写し(勤務を分けた現場。新しく作るときも今の勤務の写しになる)には、時刻を受け取らない(保存すると勤務の時刻に戻るため)
  def cycle_params
    params.require(:rotation_group).permit(:name, *hour_fields, :slot_duration_minutes, :base_rotation)
  end

  def rotation_group_settings_params
    params.require(:rotation_group).permit(*hour_fields, :slot_duration_minutes)
  end

  def hour_fields = shift_copy? ? [] : %i[start_time end_time]

  def shift_copy? = (@rotation_group&.site_shift_id || Current.site_shift).present?

  # 勤務の写しに、勤務と違う時刻が送られてきたとき(画面の古いタブなど)の知らせ。時刻は変えていないと正直に書く
  def shift_hours_ignored_alert
    shift = @rotation_group.site_shift
    return unless shift

    sent = params.fetch(:rotation_group, {}).values_at(:start_time, :end_time)
    return if sent.all?(&:blank?)
    return if sent == [ shift.start_time.strftime("%H:%M"), shift.end_time.strftime("%H:%M") ]

    "開始・終了の時刻は変えていません。このローテーションの時刻は勤務の時刻（#{shift.name} #{shift.hours_label}）です。勤務の時刻は［勤務の分け方］の画面で変えます。"
  end
end
