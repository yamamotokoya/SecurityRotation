class PostsController < ApplicationController
  before_action :set_post, only: %i[show edit update destroy toggle_activation]
  # 配置場所を消すと、その日の時間割も作り直すので、変更の記録に残す
  include ScheduleChangeRecording
  record_schedule_changes(only: :destroy) { "配置場所「#{@post.name}」の削除" }
  record_schedule_changes(only: :update) { "配置場所「#{@post.name}」の変更" }

  def index
    @posts = Post.includes(:post_activations).to_a
  end

  def show
  end

  def new
    @post = Post.new(rotation_type: "single_post")
    build_blank_requirement(@post)
  end

  def edit
    build_blank_requirement(@post)
  end

  def create
    @post = Post.new(post_params)

    if @post.save
      PostGroupMembership.sync!(@post)
      redirect_to posts_path, notice: "配置場所「#{@post.name}」を作成しました。"
    else
      build_blank_requirement(@post)
      render :new, status: :unprocessable_entity
    end
  end

  def update
    if @post.update(post_params)
      PostGroupMembership.sync!(@post)
      # return_to があればそこへ、なければデフォルト（例: posts_path）へリダイレクト
      redirect_to url_from(params[:return_to]) || posts_path, notice: "配置場所の情報を更新しました。"
    else
      build_blank_requirement(@post)
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    # ★ 追加：所属していたグループを先に控えておく(destroy後は
    # rotation_group_postsが無くなり辿れなくなるため)
    groups = @post.rotation_groups.to_a

    @post.destroy

    # ポスト自身のコマはdependent: :destroyで消えるが、それだけだと
    # 「削除したポストを担当していた時間帯だけ、出勤しているはずの
    # スタッフがどのコマにも存在しない」という穴が残ってしまう。
    # 担当ポストが1つも残らなくなったグループは丸ごと削除し、他の
    # ポストが残っているグループは、その場で時間割を作り直して
    # スタッフを再配置する(手動でドラッグ調整していた分はリセットされる)。
    disbanded_names = []
    regenerated_names = []
    orphaned_staffs = []

    groups.each do |group|
      if group.posts.reload.empty?
        disbanded_names << group.name
        # ★ 追加：グループを消す前に担当スタッフを控えておく。他のグループにも
        # 所属していれば移動先で引き続き配置されるが、このグループにしか
        # 所属していなかったスタッフは行き場を失う(グループ推測での自動再配置は
        # 前回の二重配置事故の原因になったため行わない)。誰が行き場を失ったかを
        # 削除完了メッセージではっきり伝える。
        group.staffs_on(Current.work_date).to_a.each { |staff| orphaned_staffs << staff unless orphaned_staffs.include?(staff) }
        group.destroy
      else
        regenerated_names << group.name if RotationScheduleGenerator.new(group, assignments: Current.work_day.assignments).call
      end
    end

    orphaned_staffs.select! { |staff| !RotationGroupStaff.exists?(staff: staff, work_date: Current.work_date) }

    redirect_to posts_url, notice: destroy_notice(disbanded_names, regenerated_names, orphaned_staffs)
  end

  # ★ 追加：本日この配置場所が必要かどうかの切り替えアクション
  # (StaffsController#toggle_attendance と同じ考え方)
  #
  # 循環グループに入っている配置場所は、配置場所一覧の2つの欄に出る。
  # グループの欄で押すと「グループで必要」、単独交代の欄で押すと「単独で必要」(solo)。
  # 同じ使い方で必要になっているときに押すと不要に、違う使い方なら押した方に切り替える
  def toggle_activation
    solo = @post.in_cycle? && params[:solo] == "1"
    activation = @post.post_activations.find_by(active_date: Current.work_date)
    day = helpers.work_day_word

    if activation && activation.solo? == solo
      activation.destroy
      flash_msg = "「#{@post.name}」を#{day}『不要』に変更しました。"
    else
      PostActivation.set!(@post, Current.work_date, solo:)
      flash_msg =
        if solo then "「#{@post.name}」を#{day}は単独交代で『必要』にしました（班「#{@post.rotation_group_code}」では回しません）。"
        elsif @post.in_cycle? then "「#{@post.name}」を#{day}は班「#{@post.rotation_group_code}」で『必要』にしました！"
        else "「#{@post.name}」を#{day}『必要』に変更しました！"
        end
    end

    redirect_back fallback_location: posts_path, notice: flash_msg
  end

  # 休憩回しを班の中だけで回すか(標準)、班をまたいで全部の持ち場で回すか(小さい現場向け)。
  # 現場ごとの設定で、次に時間割を作るときから使う
  def relief_mode
    shared = params[:shared_relief] == "1"
    Current.site.update!(shared_relief: shared)
    mode = shared ? "休憩回しが班をまたいで全部の持ち場を回る" : "班の中で休憩を回す"
    redirect_to posts_path(anchor: "relief-mode"), notice: "休憩の回し方を「#{mode}」にしました。次に時間割を作るときから使います。"
  end

  # 循環グループ単位で、その日の必要/不要をまとめて切り替える。
  # 必要にするときは、単独で使う指定になっている配置場所もグループで回すよう揃える
  def toggle_group_activation
    group_code = params[:group_code].presence
    posts_in_group = group_code ? Post.for_rotation.where(rotation_type: "multi_post", rotation_group_code: group_code).includes(:post_activations).to_a : []

    if posts_in_group.empty?
      redirect_back fallback_location: posts_path, alert: "「#{group_code}」に入っている配置場所が見つかりません。"
      return
    end

    if posts_in_group.all? { |post| post.active_on?(Current.work_date) && !post.solo_on?(Current.work_date) }
      PostActivation.where(post_id: posts_in_group.map(&:id), active_date: Current.work_date).destroy_all
      flash_msg = "班「#{group_code}」を#{helpers.work_day_word}『不要』に変更しました。"
    else
      posts_in_group.each { |post| PostActivation.set!(post, Current.work_date, solo: false) }
      flash_msg = "班「#{group_code}」（#{posts_in_group.size}カ所）を#{helpers.work_day_word}『必要』に変更しました！"
    end

    redirect_back fallback_location: posts_path, notice: flash_msg
  end

  private

  # 必要な資格の入力欄を1行ぶん空欄で用意しておく(fields_forは既存の分しか描かないため)
  def build_blank_requirement(post)
    post.post_qualification_requirements.build(required_count: 1)
  end

  def set_post
    @post = Post.find(params[:id])
  end

  # ★ 追加：ポスト削除に伴ってグループが削除された/時間割が作り直された
  # ことを、警告として伝える通知文を組み立てる
  def destroy_notice(disbanded_names, regenerated_names, orphaned_staffs)
    parts = [ "配置場所を削除しました。" ]

    if disbanded_names.any?
      parts << "担当の配置場所がなくなった班「#{disbanded_names.join('」「')}」を削除しました。"
    end

    if regenerated_names.any?
      parts << "班「#{regenerated_names.join('」「')}」の時間割を作り直しました(手動で調整していた内容はリセットされています)。"
    end

    if orphaned_staffs.any?
      parts << "次のスタッフはどの班にも所属しなくなりました：#{orphaned_staffs.map(&:name).join('、')}。" \
        "配置の画面で「この配置で時間割を作る」をやり直すか、班の編集から配置先を割り当ててください。"
    end

    parts.join
  end

  # 循環グループへの出し入れは循環グループの画面で行う。ここで選べる型は単独交代と固定配置だけ
  def post_params
    permitted = params.require(:post).permit(
      :name,
      :required_count,
      :important,
      :min_a_count,
      :rotation_type,
      :exception_only,
      :staff_guide,
      post_qualification_requirements_attributes: [ :id, :qualification_id, :required_count, :_destroy ]
    )
    permitted.delete(:rotation_type) unless %w[single_post fixed].include?(permitted[:rotation_type])
    permitted
  end
end
