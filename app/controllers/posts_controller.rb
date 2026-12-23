class PostsController < ApplicationController
  # 済んだ日の「必要」は見るだけ(WorkDay.closed? の先頭)。配置場所の登録・編集そのものはできる
  refuse_on_closed_day only: %i[toggle_activation toggle_group_activation]
  before_action :set_post, only: %i[show edit update destroy toggle_activation]
  # 配置場所を消すと、その日の時間割も作り直すので、変更の記録に残す
  include ScheduleChangeRecording
  record_schedule_changes(only: :destroy) { "配置場所「#{@post.name}」の削除" }
  record_schedule_changes(only: :update) { "配置場所「#{@post.name}」の変更" }

  def index
    # まだ決めていない日の基本の配置場所を先に「必要」にしてから、その日の必要をまとめて読む
    # (一覧の Post#active_on? は、先に読んだ分で見る。配置場所ごとに問い合わせない)
    PostActivation.fill_base_posts_on!(Current.work_date)
    # 各行に出す詳細(posts/_details)の資格・必要な勤務も、まとめて読む
    @posts = Post.includes(:post_activations, :post_site_shifts, post_qualification_requirements: :qualification).to_a
  end

  # 配置場所の登録・編集(最初に1回、現場の配置場所と基本の配置場所を決める画面)。
  # その日の「必要」は見ないので、基本の配置場所を埋めない
  def manage
    @posts = Post.order(:id).to_a
  end

  def show
  end

  # 新しく作る配置場所は「基本の配置場所」にチェックを入れて出す(2026-12-11。使い始めた人が、次の日に全部「不要」に
  # 戻って毎日スイッチを押し直していたため)。使う日だけの配置場所は、チェックを外して作る
  def new
    @post = Post.new(rotation_type: "single_post", base_post: true)
    build_blank_requirement(@post)
  end

  def edit
    build_blank_requirement(@post)
  end

  def create
    @post = Post.new(post_params)

    if save_post { save_with_shifts { @post.save } }
      flash_skipped_schedules(PostGroupMembership.sync!(@post))
      add_to_decided_days_if_base(@post)
      redirect_to manage_posts_path, notice: "配置場所「#{@post.name}」を作成しました。"
    else
      build_blank_requirement(@post)
      render :new, status: :unprocessable_entity
    end
  end

  def update
    was_base = PostActivation.base_post?(@post.id)
    # 資格の名前は params を作るとき(resolve_qualification_names)に資格へ直すので、保存の前に作っておく
    # (save_post が登録できなかった資格を見てから保存するため)
    attributes = inline_post_params
    if save_post { save_with_shifts { @post.update(attributes) } }
      flash_skipped_schedules(PostGroupMembership.sync!(@post))
      add_to_decided_days_if_base(@post, was_base:)
      # return_to があればそこへ、なければ登録・編集の画面へ。
      # 登録・編集の一覧の行で時間だけ直したとき(inline)は、その行へ戻すだけにする
      # (上に知らせを出すと、見えない所に出るだけなので)
      notice = params[:inline].present? ? nil : "配置場所の情報を更新しました。"
      redirect_to url_from(params[:return_to]) || manage_posts_path, notice: notice
    else
      build_blank_requirement(@post)
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    # ★ 追加：所属していたグループを先に控えておく(destroy後は
    # rotation_group_postsが無くなり辿れなくなるため)
    groups = @post.rotation_groups.to_a
    # 時間割の有無も消す前に控える(消した配置場所のコマだけだった班を「時間割の無い班」と見ないため)
    had_slots = groups.to_h { |group| [ group.id, group.slots_on(Current.work_date).exists? ] }

    @post.destroy
    # この配置場所にだけ付いていた資格は消す(Qualification の先頭)
    Qualification.prune_unused!

    # ポスト自身のコマはdependent: :destroyで消えるが、それだけだと
    # 「削除したポストを担当していた時間帯だけ、出勤しているはずの
    # スタッフがどのコマにも存在しない」という穴が残ってしまう。
    # 担当ポストが1つも残らなくなったグループは丸ごと削除し、他の
    # ポストが残っているグループは、その場で時間割を作り直して
    # スタッフを再配置する(手動でドラッグ調整していた分はリセットされる)。
    disbanded_names = []
    regenerated_names = []
    orphaned_staffs = []
    # 出勤が上限を超えた日は、メンバーがいて時間割の無い班の時間割を一から作らない(すでにある時間割の作り直しは続ける)
    limit = AttendanceLimit.new
    skipped_names = []

    # 済んだ日(WorkDay.closed? の先頭)を開いたまま消したときは、その日の時間割を作り直さない(見るだけの日なので)
    closed = work_day_closed?

    # 勤務を分けた現場では、写しごとにその勤務(Current.site_shift)で作り直す(その勤務の名札の配置・出勤で。
    # 休憩回しを勤務をまたいで組まないように)。元(勤務の無いローテーション)は時間割に使わないので作り直さない
    split = Current.site.split_shifts?

    groups.each do |group|
      Current.set(site_shift: split ? group.site_shift : Current.site_shift) do
        if group.posts.reload.empty?
          disbanded_names |= [ group.name ]
          # ★ 追加：グループを消す前に担当スタッフを控えておく。他のグループにも
          # 所属していれば移動先で引き続き配置されるが、このグループにしか
          # 所属していなかったスタッフは行き場を失う(グループ推測での自動再配置は
          # 前回の二重配置事故の原因になったため行わない)。誰が行き場を失ったかを
          # 削除完了メッセージではっきり伝える。
          group.staffs_on(Current.work_date).to_a.each { |staff| orphaned_staffs << staff unless orphaned_staffs.include?(staff) }
          group.destroy
        elsif closed || (split && group.site_shift_id.nil?)
          next
        elsif limit.blocks_new_schedule?(group, had_slots: had_slots[group.id])
          skipped_names |= [ group.name ]
        elsif RotationScheduleGenerator.new(group, assignments: Current.work_day.assignments).call
          regenerated_names |= [ group.name ]
        end
      end
    end

    orphaned_staffs.select! do |staff|
      !RotationGroupStaff.unscoped.exists?(staff:, work_date: Current.work_date, rotation_group_id: RotationGroup.across_shifts.select(:id))
    end

    flash_skipped_schedules(skipped_names)
    redirect_to manage_posts_url, notice: destroy_notice(disbanded_names, regenerated_names, orphaned_staffs)
  end

  # ★ 追加：本日この配置場所が必要かどうかの切り替えアクション
  # (StaffsController#toggle_attendance と同じ考え方)
  #
  # 循環グループに入っている配置場所は、配置場所一覧の2つの欄に出る。
  # グループの欄で押すと「グループで必要」、交代ありの配置の欄で押すと「単独で必要」(solo)。
  # 同じ使い方で必要になっているときに押すと不要に、違う使い方なら押した方に切り替える
  def toggle_activation
    solo = @post.in_cycle? && params[:solo] == "1"
    # 一覧で「必要」と出ていた基本の配置場所を、外せるように先に埋めておく(一覧を開いたときと同じ)
    PostActivation.fill_base_posts_on!(Current.work_date)
    activation = @post.post_activations.find_by(active_date: Current.work_date)
    day = helpers.work_day_word

    if activation && activation.solo? == solo
      activation.destroy
      flash_msg = "「#{@post.name}」を#{day}『不要』に変更しました。"
    else
      PostActivation.set!(@post, Current.work_date, solo:)
      flash_msg =
        if solo then "「#{@post.name}」を#{day}は交代ありの配置で『必要』にしました（ローテーション「#{@post.rotation_group_code}」では回しません）。"
        elsif @post.in_cycle? then "「#{@post.name}」を#{day}はローテーション「#{@post.rotation_group_code}」で『必要』にしました！"
        else "「#{@post.name}」を#{day}『必要』に変更しました！"
        end
    end

    back_to_switches(notice: flash_msg)
  end

  # 循環グループ単位で、その日の必要/不要をまとめて切り替える。
  # 必要にするときは、単独で使う指定になっている配置場所もグループで回すよう揃える
  def toggle_group_activation
    group_code = params[:group_code].presence
    PostActivation.fill_base_posts_on!(Current.work_date)
    posts_in_group = group_code ? Post.where(rotation_type: "multi_post", rotation_group_code: group_code).includes(:post_activations).to_a : []

    if posts_in_group.empty?
      back_to_switches(alert: "「#{group_code}」に入っている配置場所が見つかりません。")
      return
    end

    if posts_in_group.all? { |post| post.active_on?(Current.work_date) && !post.solo_on?(Current.work_date) }
      PostActivation.where(post_id: posts_in_group.map(&:id), active_date: Current.work_date).destroy_all
      flash_msg = "ローテーション「#{group_code}」を#{helpers.work_day_word}『不要』に変更しました。"
    else
      posts_in_group.each { |post| PostActivation.set!(post, Current.work_date, solo: false) }
      flash_msg = "ローテーション「#{group_code}」（#{posts_in_group.size}カ所）を#{helpers.work_day_word}『必要』に変更しました！"
    end

    back_to_switches(notice: flash_msg)
  end

  private

  # 基本にした(か基本のローテーションに入った)ときは、もう決めた日のうち今日以降の日にも「必要」で足す
  # (PostActivation の先頭の「あとで基本にしたとき」)
  # 新しく基本になったときだけ足す(前から基本で、交代のしかたなどを変えただけのときは足さない。
  # 決めた日に手動で「不要」にしていた分を「必要」に戻さないように)
  def add_to_decided_days_if_base(post, was_base: false)
    return if was_base

    PostActivation.add_base_posts_to_decided_days!([ post.id ])
  end

  # 切り替えたあとは、スイッチを押した画面へ戻る(配置の画面の［編集］からなら return_to で開いたまま戻す)
  def back_to_switches(**flash_options)
    if (url = url_from(params[:return_to]))
      redirect_to url, **flash_options
    else
      redirect_back fallback_location: posts_path, **flash_options
    end
  end

  # 配置場所と、必要な勤務(勤務を分けた現場の編集の画面だけ。Post の先頭の「必要な勤務」)を一緒に保存する。
  # 必要な勤務を全部外したときなどは、配置場所も保存しない(post.errors に理由)
  def save_with_shifts
    sent = @sent_shift_ids
    return yield unless sent && Current.site.split_shifts?

    Post.transaction do
      yield && @post.set_shifts!(Array(sent)) || raise(ActiveRecord::Rollback)
    end || false
  end

  # 配置場所を保存し、どこにも付いていない資格を消す(Qualification の先頭)。
  # その場で登録できなかった資格(見本の上限など)があれば、保存せずに理由を出す
  def save_post
    saved = @qualification_errors.blank? && yield
    @qualification_errors&.each { |message| @post.errors.add(:base, message) }
    Qualification.prune_unused!
    saved
  end

  # 必要な資格の欄の資格名を、資格(今ある資格か、その場で登録した資格)に直す。
  # 名前を消した行は、その条件を削除する。名前も資格も無い新しい行は送らない(Post の reject_if)
  def resolve_qualification_names(attributes)
    return attributes if attributes.blank?

    @qualification_errors = []
    attributes.each_value do |row|
      next unless row.key?(:qualification_name)

      # 名前は残す(保存できずに画面を出し直したとき、入れた名前のまま見せる)
      name = row[:qualification_name] = Qualification.clean_name(row[:qualification_name])
      if name.empty?
        row[:_destroy] = "1" if row[:id].present?
        row[:qualification_id] = ""
        next
      end

      qualification = Qualification.named(name)
      if qualification.persisted?
        row[:qualification_id] = qualification.id
      else
        @qualification_errors << "資格「#{qualification.name}」を登録できませんでした（#{qualification.errors.full_messages.to_sentence}）"
        row[:qualification_id] = ""
      end
    end
    attributes
  end

  # 必要な資格の入力欄を1行ぶん空欄で用意しておく(fields_forは既存の分しか描かないため)
  def build_blank_requirement(post)
    post.post_qualification_requirements.build(required_count: 1)
  end

  def set_post
    @post = Post.find(params[:id])
  end

  # ★ 追加：ポスト削除に伴ってグループが削除された/時間割が作り直された
  # ことを、警告として伝える通知文を組み立てる
  # 出勤が上限を超えた日に、時間割を作らなかった班があれば、上限の案内を出す
  def flash_skipped_schedules(names)
    return if names.blank?

    flash[:alert] = "ローテーション「#{names.join('」「')}」の時間割は作っていません。#{AttendanceLimit.new.exceeded_message('作成')}"
    flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
  end

  def destroy_notice(disbanded_names, regenerated_names, orphaned_staffs)
    parts = [ "配置場所を削除しました。" ]

    if disbanded_names.any?
      parts << "担当の配置場所がなくなったローテーション「#{disbanded_names.join('」「')}」を削除しました。"
    end

    if regenerated_names.any?
      parts << "ローテーション「#{regenerated_names.join('」「')}」の時間割を作り直しました(手動で調整していた内容はリセットされています)。"
    end

    if orphaned_staffs.any?
      parts << "次のスタッフはどのローテーションにも所属しなくなりました：#{orphaned_staffs.map(&:name).join('、')}。" \
        "配置の画面で「この配置で時間割を再作成する」を押すか、ローテーションの編集から配置先を割り当ててください。"
    end

    parts.join
  end

  # 配置場所の登録・編集の一覧(inline)では、必要な時間の欄に勤務の時間(始業・終業)を入れて見せている。
  # その時刻のまま保存したら、空(一日中)として扱う。始業・終業をあとで変えても、古い時刻が残らないように
  def inline_post_params
    permitted = post_params
    return permitted unless params[:inline].present? && permitted.key?(:need_start)

    if [ permitted[:need_start], permitted[:need_end] ] == @post.working_hours
      permitted[:need_start] = permitted[:need_end] = ""
    end
    permitted
  end

  # 循環グループへの出し入れは循環グループの画面で行う。ここで選べる型は交代ありの配置と固定配置だけ
  def post_params
    permitted = params.require(:post).permit(
      :name,
      :required_count,
      :important,
      :min_a_count,
      :rotation_type,
      :base_post,
      :need_start,
      :need_end,
      :break_start,
      :break_end,
      :staff_guide,
      :burden,
      post_qualification_requirements_attributes: [ :id, :qualification_id, :qualification_name, :required_count, :_destroy ],
      site_shift_ids: []
    )
    # 必要な勤務は配置場所の列ではないので分けて持ち、保存のあとに Post#set_shifts! で書く(save_with_shifts)
    @sent_shift_ids = permitted.delete(:site_shift_ids)
    resolve_qualification_names(permitted[:post_qualification_requirements_attributes])
    permitted.delete(:rotation_type) unless %w[single_post fixed].include?(permitted[:rotation_type])
    permitted
  end
end
