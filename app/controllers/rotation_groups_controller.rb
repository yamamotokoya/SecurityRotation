class RotationGroupsController < ApplicationController
  # 勤務を分けた現場は、勤務のタブで今の勤務(Current.site_shift)を決める。ローテーションを開いた・動かしたときは、
  # そのローテーションの勤務にそろえる(set_rotation_group)
  include ShiftScoped
  # 設定の画面(一覧・作る・編集・ローテーション順・削除)は勤務のタブを使わない(作り手の決め 2026-12-17)。
  # 1画面に勤務ごとの欄を並べ、開いても配置の画面のタブ(セッション)を変えない。時間割を作り直すときだけ、
  # 写しごとにその勤務(Current.set(site_shift:))で作り直す。タブはその日の作業の画面(時間割・コマの操作)だけで使う
  SETTING_ACTIONS = %i[index new create edit update edit_sequence update_sequence destroy copy_shift].freeze
  skip_before_action :set_site_shift, only: SETTING_ACTIONS
  # 済んだ日の時間割は見るだけ(WorkDay.closed? の先頭)。ローテーションの設定(時刻・交代の間隔・ローテーション順)の
  # 保存はできるが、済んだ日の時間割は作り直さない(regenerate_schedule)
  refuse_on_closed_day only: %i[generate_schedule generate_by_code update_time_slot add_staff swap_staff_schedules]
  before_action :set_rotation_group, only: %i[show edit update destroy generate_schedule update_time_slot add_staff swap_staff_schedules edit_sequence update_sequence copy_shift]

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
  record_schedule_changes(only: :copy_shift) { "ローテーション「#{@rotation_group.name}」の#{@copied_to&.name}を#{@copied_from&.name}と同じに" }

  # ★ 修正: 交代ありの配置・固定配置のポストにも内部管理用に専用のRotationGroupが
  # 自動的に作られるが、これらはユーザーが「グループ」として意識して管理する
  # 対象ではない(配置場所一覧の方で個別に管理する)。一覧には本来の循環
  # グループ(multi_post)だけを表示する。
  # 勤務を分けた現場は、同じ名前の元と勤務ごとの写しを1行にまとめる(行は元。無ければ最初の勤務の写し)。
  # @shift_copies: 名前 → { 勤務ID → 写し }(時間設定の列に勤務ごとの時刻・交代の間隔・回る配置場所を出す)
  def index
    groups = RotationGroup.multi_post.order(:name).to_a
    @shift_list = Current.site.split_shifts? ? Current.site.shift_list : []
    if @shift_list.any?
      @shift_copies = groups.select(&:site_shift_id).group_by(&:name).transform_values { |rows| rows.index_by(&:site_shift_id) }
      # 配置場所ごとの必要な勤務(Post#shift_ids)をまとめて読む(行ごとに問い合わせない)
      @post_shift_rows = PostSiteShift.where(post_id: Post.select(:id)).pluck(:post_id, :site_shift_id)
                                      .group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
      groups = groups.group_by(&:name).values.map { |rows| representative_of(rows) }
    end
    @rotation_groups = groups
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
    load_shift_cards if Current.site.split_shifts?
  end

  def edit
    return unless @rotation_group.multi_post?

    # 時間割の画面などから勤務の写しを開いたときは、その勤務のタブを開く(_shift_form)
    @opened_shift_id = @rotation_group.site_shift_id
    use_representative if split_cycle?
    load_cycle_post_choices
    load_shift_cards if split_cycle?
  end

  # 勤務を分けた現場では、勤務のタブを開いていても元(勤務の無いローテーション)を作り、全部の勤務の写しをフォームの値で作る
  # (save_cycle の ensure_shift_copies!)。前は今のタブの勤務の写しだけがフォームの値になり、元とほかの勤務の写しは
  # 30分の既定の間隔で作られていた(2026-12-17)。元の時刻は現場の始業・終業(写しの時刻は勤務の時刻)
  def create
    attributes = cycle_params.merge(rotation_type: "multi_post")
    if Current.site.split_shifts?
      attributes = attributes.merge(site_shift_id: nil, start_time: Current.site.default_start_time, end_time: Current.site.default_end_time)
    end
    @rotation_group = RotationGroup.new(attributes)
    return save_split_cycle(:new) if Current.site.split_shifts?

    save_cycle(:new, "ローテーション「%s」を作りました。")
  end

  def update
    return update_times unless @rotation_group.multi_post?

    if split_cycle?
      use_representative
      @rotation_group.assign_attributes(cycle_params.except(:start_time, :end_time, :slot_duration_minutes))
      return save_split_cycle(:edit)
    end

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
  # 勤務を分けた現場では、勤務ごとのローテーション順(写しごと)。勤務は ?shift= で受け取る(タブは使わない)。
  # 指定が無ければ、開いた写しの勤務か、最初の勤務(use_sequence_shift)
  # 並びに出すのは、その勤務で使う配置場所だけ(RotationGroup#shift_candidate_posts)。開いただけでは写しを作らない
  # (写しが無い勤務は、作るときと同じ値〈最初の勤務の写し、無ければ元〉で見せ、保存したときに作る)
  def edit_sequence
    use_sequence_shift(create: false)
    load_sequence_items(@sequence_group || @rotation_group)
  end

  def update_sequence
    use_sequence_shift
    redirect_target = url_from(params[:return_to]) || @rotation_group

    @rotation_group.sequence_items = parse_sequence_params(params[:sequence_items])

    if @rotation_group.save
      # 勤務を分けた現場は「遅番のローテーション順を更新し、遅番の時間割に反映しました。」
      shift_name = @sequence_shift&.name
      what = shift_name ? "#{shift_name}のローテーション順" : "ローテーション順"
      case Current.set(site_shift: @rotation_group.site_shift) { regenerate_schedule }
      when false
        redirect_to redirect_target, alert: "#{what}は更新しましたが、時間割の再作成に失敗しました。"
      when :closed
        redirect_to redirect_target, notice: "#{what}を更新しました。#{closed_day_kept_note}"
      when true
        redirect_to redirect_target, notice: shift_name ? "#{what}を更新し、#{shift_name}の時間割に反映しました。" : "#{what}を更新しました。"
      else
        redirect_to redirect_target, notice: "#{what}を更新しました。"
      end
    else
      load_sequence_items(@rotation_group)
      render :edit_sequence, status: :unprocessable_entity
    end
  end

  # ［早番と同じにする］(勤務を分けた現場のローテーションの編集の画面。作り手の決め 5)。
  # 最初の勤務の交代の間隔・ローテーション順・コマごとの交代時間を、?shift= の勤務へ写し、その勤務の時間割だけ作り直す
  def copy_shift
    shifts = Current.site.split_shifts? ? Current.site.shift_list : []
    @copied_from = shifts.first
    @copied_to = shifts.find { |shift| shift.id.to_s == params[:shift].to_s }
    # 戻ったら、写した勤務のタブを開く(_shift_form)
    back = edit_rotation_group_path(@rotation_group, return_to: url_from(params[:return_to]).presence, shift: @copied_to&.id)
    unless @rotation_group.multi_post? && @copied_to && @copied_to != @copied_from
      return redirect_to back, alert: "写す先の勤務が見つかりません。"
    end

    @rotation_group.ensure_shift_copies!
    target = @rotation_group.copy_shift!(from: @copied_from, to: @copied_to)
    what = "#{@copied_to.name}の交代の間隔・ローテーション順・コマごとの交代時間を#{@copied_from.name}と同じにしました。"
    result = Current.set(site_shift: @copied_to) { regenerate_group(target) }
    case result
    when true    then redirect_to back, notice: "#{what}#{@copied_to.name}の時間割に反映しました。"
    when false   then redirect_to back, notice: what, alert: "#{@copied_to.name}の時間割の作り直しに失敗しました。"
    when :closed then redirect_to back, notice: "#{what}#{closed_day_kept_note}"
    else              redirect_to back, notice: what
    end
  end

  private

  # 勤務を分けた現場のローテーション(配置場所を回るもの)。編集の画面は勤務ごとの欄を並べる
  def split_cycle? = @rotation_group.multi_post? && Current.site.split_shifts?

  # 同じ名前の元・写しのうち、一覧の行・編集の画面の出どころにするもの(元。無ければ勤務の並び順で最初の写し)
  def representative_of(rows)
    order = Current.site.shift_list.map(&:id)
    rows.find { |row| row.site_shift_id.nil? } || rows.min_by { |row| order.index(row.site_shift_id) || order.size }
  end

  # 勤務を分けた現場で写しを開いたとき(時間割の画面の［時間の編集］など)も、元を出どころにして全部の勤務の欄を出す
  def use_representative
    @rotation_group = representative_of(RotationGroup.across_shifts.multi_post.where(name: @rotation_group.name).to_a)
  end

  # ローテーション順の画面の勤務(勤務を分けた現場だけ)。?shift= の勤務の写しにする。
  # 指定が無ければ、開いた写しのまま(元を開いたときは最初の勤務の写し)。
  # 写しが無いとき: 保存(create: true)なら作る(作り手の決め 2)。開いただけ(create: false)なら作らず、作るときと同じ値の
  # 保存しない写しを @sequence_group に入れる(@rotation_group は開いたもののまま。フォームの送り先は ?shift= 付き)
  def use_sequence_shift(create: true)
    return unless split_cycle?

    shifts = Current.site.shift_list
    @sequence_shift = shifts.find { |shift| shift.id.to_s == params[:shift].to_s } if params[:shift].present?
    @sequence_shift ||= shifts.find { |shift| shift.id == @rotation_group.site_shift_id } || shifts.first
    return if @rotation_group.site_shift_id == @sequence_shift.id

    copy = RotationGroup.across_shifts.find_by(name: @rotation_group.name, site_shift_id: @sequence_shift.id)
    if copy
      @rotation_group = copy
    elsif create
      @rotation_group.ensure_shift_copies!
      @rotation_group = RotationGroup.across_shifts.find_by!(name: @rotation_group.name, site_shift_id: @sequence_shift.id)
    else
      @sequence_group = RotationGroup.new(name: @rotation_group.name, rotation_type: "multi_post", site_shift: @sequence_shift)
      Current.set(site_shift: @sequence_shift) { RotationGroup.send(:copy_from_source!, @sequence_group, @rotation_group.name) }
    end
  end

  # ローテーション順の画面の並び(その勤務で使う配置場所だけ)
  def load_sequence_items(group)
    posts = group.shift_candidate_posts.to_a
    @sequence_items = group.normalized_sequence_items(posts)
    @posts_by_id = posts.index_by(&:id)
  end

  # 勤務ごとの欄(勤務を分けた現場の、ローテーションを作る・編集の画面)。
  # 1つの欄: 勤務・その勤務の写し・交代の間隔・回る配置場所(その勤務で使う配置場所。Post#shift_ids)。
  # 保存できずに出し直すときは、送られた値で出す
  def load_shift_cards
    shifts = Current.site.shift_list
    name = @rotation_group.name_in_database
    copies = name ? RotationGroup.across_shifts.where(name:).where.not(site_shift_id: nil).index_by(&:site_shift_id) : {}
    post_shifts = Post.where(id: @chosen_post_ids).to_h { |post| [ post.id, post.shift_ids ] }
    @shift_cards = shifts.map do |shift|
      sent = submitted_shift_values(shift)
      copy = copies[shift.id]
      slot = sent ? sent[:slot] : (copy || @rotation_group).slot_duration_minutes
      post_ids = sent ? sent[:post_ids] : @chosen_post_ids.select { |id| post_shifts[id]&.include?(shift.id) }
      # ローテーション順(その勤務で使う配置場所だけで並べる。RotationGroup#shift_candidate_posts)
      sequence = nil
      if copy
        shift_posts = copy.shift_candidate_posts.to_a
        sequence = copy.normalized_sequence_items(shift_posts).map { |item| item["type"] == "rest" ? "rest" : item["post_id"] }
        names = shift_posts.index_by(&:id)
        sequence_names = sequence.filter_map { |item| item == "rest" ? "休憩" : names[item]&.name }
      end
      { shift:, copy:, slot:, post_ids:, sequence:, sequence_names:, first: shift == shifts.first, first_name: shifts.first.name }
    end
    # 最初の勤務と違うか(勤務のタブの印)。交代の間隔・回る配置場所は画面で変えると Stimulus(shift_tabs)が見直す。
    # ローテーション順は、回る配置場所が同じときだけ比べる(配置場所が違えば、それだけで「違う」になる)
    first = @shift_cards.first
    @shift_cards.each do |card|
      card[:sequence_differs] = !card[:first] && card[:sequence] && first[:sequence] &&
        card[:post_ids].sort == first[:post_ids].sort && card[:sequence] != first[:sequence]
      card[:differs] = !card[:first] &&
        (card[:slot].to_s != first[:slot].to_s || card[:post_ids].sort != first[:post_ids].sort || card[:sequence_differs])
    end
    # 開く勤務のタブ: 直す所のある勤務 → ?shift= → 前に開いていたタブ(open_shift) → 開いた写しの勤務 → 最初の勤務
    ids = shifts.map(&:id)
    wanted = [ *@error_shift_ids, params[:shift].presence&.to_i, params[:open_shift].presence&.to_i, @opened_shift_id ]
    @open_shift_id = wanted.find { |id| ids.include?(id) } || ids.first
  end

  # 勤務の欄から送られた値(shifts[勤務ID][slot_duration_minutes]・shifts[勤務ID][post_ids][])。
  # 欄が無い送信(前の形の画面・テスト)は、全部の勤務に rotation_group の交代の間隔・回る配置場所を使う
  def submitted_shift_values(shift)
    row = params.dig(:shifts, shift.id.to_s)
    if row
      { slot: row[:slot_duration_minutes].to_s.strip, post_ids: Array(row[:post_ids]).compact_blank.map(&:to_i) }
    elsif params.dig(:rotation_group, :post_ids) || params.dig(:rotation_group, :slot_duration_minutes)
      { slot: (params.dig(:rotation_group, :slot_duration_minutes).presence || @rotation_group.slot_duration_minutes).to_s,
        post_ids: Array(params.dig(:rotation_group, :post_ids)).compact_blank.map(&:to_i) }
    end
  end

  # 勤務を分けた現場のローテーションを作る・保存する(勤務ごとの欄。作り手の決め 2026-12-17)。
  # - 名前・基本の印は全部の勤務にそろう(RotationGroup#sync_copies)
  # - 勤務ごとに交代の間隔と回る配置場所を保存する。どれかの勤務で選んだ配置場所がこのローテーションに入り、
  #   どの勤務でも選ばなかった配置場所は交代ありの配置に戻る。選ばなかった勤務では、その配置場所は要らない(案A。Post#set_shifts!)
  # - 時間割は、変わった勤務の写しだけ作り直す(配置場所の出し入れ・名前を変えたときは PostGroupMembership.sync! が全部の勤務で作り直す)
  # - 欄が送られてこなかった勤務(編集を開いたあとに足された勤務など)は、交代の間隔も配置場所ごとの必要な勤務も変えない
  # - ある勤務で回る配置場所は、2カ所以上か0カ所(その勤務ではこのローテーションを使わない)。1カ所だけなら保存しない
  # - どの勤務でも選ばずにローテーションから外した配置場所は、必要な勤務の決まりを消して全部の勤務に戻す(Post#clear_shifts!)
  def save_split_cycle(form)
    shifts = Current.site.shift_list
    plan = shifts.to_h { |shift| [ shift, submitted_shift_values(shift) ] }
    old_name = @rotation_group.name_in_database
    members_before = old_name ? Post.where(rotation_type: "multi_post", rotation_group_code: old_name).to_a : []
    # 欄の無い勤務は、今その勤務で回っている配置場所のまま(配置場所がローテーションから外れないように数える)
    kept_ids = members_before.select { |post| plan.any? { |shift, row| row.nil? && post.shift_ids.include?(shift.id) } }.map(&:id)
    union_ids = (plan.values.compact.flat_map { |row| row[:post_ids] } + kept_ids).uniq
    @rotation_group.chosen_posts = Post.where(id: union_ids).to_a
    # 直す所のある勤務(保存できずに出し直すとき、その勤務のタブを開く。_shift_form)
    @error_shift_ids = []
    slot_errors = plan.filter_map do |shift, row|
      next if row.nil?

      message = if !(row[:slot].match?(/\A\d+\z/) && row[:slot].to_i >= RotationGroup::MIN_SLOT_MINUTES)
        "#{shift.name}の交代の間隔は#{RotationGroup::MIN_SLOT_MINUTES}分以上にしてください"
      elsif row[:post_ids].size.between?(1, RotationGroup::MIN_CYCLE_POSTS - 1)
        "#{shift.name}は配置場所を#{RotationGroup::MIN_CYCLE_POSTS}カ所以上選ぶか、全部外してください（全部外すと、#{shift.name}ではこのローテーションを使いません）"
      end
      @error_shift_ids << shift.id if message
      message
    end
    # 元(新しい写しの値の出どころ・分けるのをやめたときの戻り先)の交代の間隔は、最初の勤務の値にする
    first_slot = plan[shifts.first]&.dig(:slot)
    @rotation_group.slot_duration_minutes = first_slot.to_i if slot_errors.empty? && first_slot
    @rotation_group.slot_duration_minutes ||= RotationGroup::DEFAULT_SLOT_MINUTES

    changed = []
    synced = false
    skipped = []
    saved = RotationGroup.transaction do
      valid = @rotation_group.valid?
      slot_errors.each { |message| @rotation_group.errors.add(:base, message) }
      next false unless valid && slot_errors.empty? && @rotation_group.save

      @rotation_group.ensure_shift_copies!
      copies = RotationGroup.across_shifts.where(name: @rotation_group.name).where.not(site_shift_id: nil).index_by(&:site_shift_id)
      plan.each do |shift, row|
        copy = copies[shift.id]
        next if row.nil? || copy.nil? || copy.slot_duration_minutes == row[:slot].to_i

        copy.update!(slot_duration_minutes: row[:slot].to_i)
        changed |= [ shift.id ]
      end
      # 配置場所ごとの、このローテーションを回る勤務
      @rotation_group.chosen_posts.each do |post|
        before = post.shift_ids
        ids = shifts.select { |shift| plan[shift] ? plan[shift][:post_ids].include?(post.id) : before.include?(shift.id) }.map(&:id)
        next if before.sort == ids.sort

        unless post.set_shifts!(ids)
          post.errors.full_messages.each { |message| @rotation_group.errors.add(:base, message) }
          raise ActiveRecord::Rollback
        end
        changed |= (before - ids) | (ids - before)
      end
      chosen_ids = @rotation_group.chosen_posts.map(&:id)
      members_before.reject { |post| chosen_ids.include?(post.id) }.each do |post|
        post.update!(rotation_type: "single_post")
        post.clear_shifts!
        skipped |= PostGroupMembership.sync!(post)
        synced = true
      end
      renamed = old_name && old_name != @rotation_group.name
      before_ids = members_before.map(&:id)
      @rotation_group.chosen_posts.each do |post|
        next unless renamed || !before_ids.include?(post.id)

        post.update!(rotation_type: "multi_post", rotation_group_code: @rotation_group.name)
        skipped |= PostGroupMembership.sync!(post)
        synced = true
      end
      true
    end

    unless saved
      load_cycle_post_choices
      load_shift_cards
      return render form, status: :unprocessable_entity
    end

    if @rotation_group.base_rotation?
      added = @rotation_group.saved_change_to_base_rotation? ? @rotation_group.chosen_posts : @rotation_group.chosen_posts - members_before
      PostActivation.add_base_posts_to_decided_days!(added.map(&:id))
    end
    # 配置場所の出し入れ・名前の変更は sync! が全部の勤務で作り直した。そうでなければ、変わった勤務だけ作り直す
    results = synced ? shifts_with_slots(shifts) : regenerate_shift_copies(shifts.select { |shift| changed.include?(shift.id) })
    alerts = []
    if skipped.any?
      alerts << "ローテーション「#{skipped.join('」「')}」の時間割は作っていません。#{AttendanceLimit.new.exceeded_message('作成')}"
      flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
    end
    failed = results.select { |_, result| result == false }.keys
    alerts << "#{failed.map(&:name).join('・')}の時間割の作り直しに失敗しました。" if failed.any?
    message = "ローテーション「#{@rotation_group.name}」を#{form == :new ? '作りました' : '更新しました'}。"
    if form == :edit
      reflected = results.select { |_, result| result == true }.keys
      if results.values.include?(:closed) then message += closed_day_kept_note
      elsif reflected.any? then message = message.sub("を更新しました。", "を更新し、#{reflected.map(&:name).join('・')}の時間割に反映しました。")
      end
    end
    redirect_to url_from(params[:return_to]) || rotation_groups_path, notice: message, alert: alerts.join.presence
  end

  # 勤務ごとに、このローテーションの写しで時間割を作り直す(時間割がある勤務だけ)。勤務 → true / false / :closed
  def regenerate_shift_copies(shifts)
    shifts.each_with_object({}) do |shift, results|
      Current.set(site_shift: shift) do
        copy = RotationGroup.find_by(name: @rotation_group.name)
        result = copy && regenerate_group(copy)
        results[shift] = result unless result.nil?
      end
    end
  end

  # 時間割のある勤務(sync! が作り直したあと。勤務 → true。済んだ日は :closed)
  def shifts_with_slots(shifts)
    shifts.each_with_object({}) do |shift, results|
      Current.set(site_shift: shift) do
        copy = RotationGroup.find_by(name: @rotation_group.name)
        results[shift] = work_day_closed? ? :closed : true if copy&.slots_on(Current.work_date)&.exists?
      end
    end
  end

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
      # 勤務ごとに回っていた決まり(必要な勤務)も消して、全部の勤務に戻す(Post#clear_shifts!)
      post.clear_shifts!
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
      notice = case regenerate_times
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

      # 勤務を分けた現場では、写しの無い勤務にも写しを作ってから配置場所を入れる(create の先頭)
      @rotation_group.ensure_shift_copies!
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
  def regenerate_schedule = regenerate_group(@rotation_group)

  def regenerate_group(group)
    return nil unless group.slots_on(Current.work_date).exists?
    return :closed if work_day_closed?

    RotationScheduleGenerator.new(group, assignments: Current.work_day.assignments).call
  end

  # 交代ありの配置などの［時間の編集］の作り直し。勤務を分けた現場の写しは交代の間隔が全部の勤務にそろうので
  # (RotationGroup の先頭の「勤務の写し」)、時間割のある勤務の写しをそれぞれの勤務で作り直す。
  # どれかが失敗したら false、どれかを作り直したら true、済んだ日は :closed、時間割が無ければ nil
  def regenerate_times
    return regenerate_schedule unless @rotation_group.site_shift_id

    copies = RotationGroup.across_shifts.where(name: @rotation_group.name).where.not(site_shift_id: nil).includes(:site_shift)
    results = copies.map { |copy| Current.set(site_shift: copy.site_shift) { regenerate_group(copy) } }.compact
    return false if results.include?(false)
    return true if results.include?(true)

    results.first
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
    # 設定の画面は、開いても配置の画面のタブ(セッション)を変えない(SETTING_ACTIONS)
    follow_group_shift(@rotation_group) unless SETTING_ACTIONS.include?(action_name.to_sym)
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
