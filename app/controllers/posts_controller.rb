class PostsController < ApplicationController
  before_action :set_post, only: %i[show edit update destroy toggle_activation select_rotation_option]

  def index
    @posts = Post.includes(:post_rotation_options).all
  end

  def show
  end

  def new
    @post = Post.new
    load_rotation_group_choices
    build_blank_rotation_options(@post)
  end

  def edit
    load_rotation_group_choices
    build_blank_rotation_options(@post)
  end

  def create
    @post = Post.new(post_params)

    if @post.save
      sync_rotation_group_membership!(@post)
      redirect_to posts_path, notice: "配置場所「#{@post.name}」を作成しました。"
    else
      load_rotation_group_choices
      build_blank_rotation_options(@post)
      render :new, status: :unprocessable_entity
    end
  end

  def update
  if @post.update(post_params)
    sync_rotation_group_membership!(@post)
    # return_to があればそこへ、なければデフォルト（例: posts_path）へリダイレクト
    redirect_to params[:return_to].presence || posts_path, notice: "ポスト情報を更新しました。"
  else
    load_rotation_group_choices
    build_blank_rotation_options(@post)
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
  def toggle_activation
    today_activation = @post.post_activations.find_by(active_date: Current.work_date)

    if today_activation
      today_activation.destroy
      flash_msg = "「#{@post.name}」を#{helpers.work_day_word}『不要』に変更しました。"
    else
      @post.post_activations.create!(active_date: Current.work_date)
      flash_msg = "「#{@post.name}」を#{helpers.work_day_word}『必要』に変更しました！"
    end

    redirect_back fallback_location: posts_path, notice: flash_msg
  end

  # ★ 追加：登録済みの候補グループ(PostRotationOption)の中から、本日この
  # 配置場所が実際に使うグループへ切り替える。1つの配置場所が複数の循環
  # グループに所属できるようにするための仕組みで、選んだ候補の内容を
  # Post#rotation_type/rotation_group_code へコピーし、実際のグループ
  # 所属(rotation_group_posts)もその場で同期する。
  def select_rotation_option
    option = @post.post_rotation_options.find_by(id: params[:post_rotation_option_id])
    unless option
      redirect_back fallback_location: posts_path, alert: "指定された候補グループが見つかりません。"
      return
    end

    @post.update!(rotation_type: option.rotation_type, rotation_group_code: option.group_code)
    sync_rotation_group_membership!(@post)

    redirect_back fallback_location: posts_path, notice: "「#{@post.name}」の循環グループを「#{option.label}」に切り替えました。"
  end

  # ★ 修正：循環グループ(循環パターン)単位で、本日の必要/不要をまとめて
  # 切り替える。「必要にする」側は、このパターンを候補登録しているだけで
  # 今は別パターンが有効になっている配置場所も含めて、まとめてこの
  # パターンへ切り替えてから必要にする。
  #
  # 1つの配置場所が複数の循環パターン(例: パターン1/パターン2/パターン3)
  # を候補登録できるようになっているが、「今日はパターン1、別の日は
  # パターン2を使う」という切り替えを配置場所ごとに個別のドロップダウンで
  # やるのは煩雑で、一部だけ切り替え忘れると「配置場所が重なる2つの
  # パターンでグループの挙動が噛み合わない」状態になってしまっていた。
  # このボタン1つで「パターンを選ぶ」と「必要にする」を同時に行えるように
  # する(「今日はパターン1が必要」＝「パターン1に揃えて必要にする」)。
  def toggle_group_activation
    group_code = params[:group_code].presence
    unless group_code
      redirect_back fallback_location: posts_path, alert: "グループの指定が正しくありません。"
      return
    end

    candidate_posts = Post.for_rotation
      .joins(:post_rotation_options)
      .where(post_rotation_options: { rotation_type: "multi_post", group_code: group_code })
      .distinct.to_a
    active_posts = Post.for_rotation.where(rotation_type: "multi_post", rotation_group_code: group_code).to_a
    posts_in_group = (candidate_posts + active_posts).uniq

    if posts_in_group.empty?
      redirect_back fallback_location: posts_path, alert: "「#{group_code}」に該当する配置場所が見つかりません。"
      return
    end

    all_active = posts_in_group.all? { |post| post.rotation_type == "multi_post" && post.rotation_group_code == group_code && post.active_on?(Current.work_date) }

    if all_active
      PostActivation.where(post_id: posts_in_group.map(&:id), active_date: Current.work_date).destroy_all
      flash_msg = "「#{group_code}」グループ全体を#{helpers.work_day_word}『不要』に変更しました。"
    else
      posts_in_group.each do |post|
        if post.rotation_type == "multi_post" && post.rotation_group_code == group_code
          # ★ 既にこのパターンを使用中でも、RotationGroupレコード自体が
          # まだ無い場合がある(例: ポストのrotation_group_codeを直接設定
          # しただけで、まだ一度もsync_rotation_group_membership!を
          # 経由していないケース)。必ず存在・同期させておく。
          RotationGroup.for_post!(post)
        else
          post.update!(rotation_type: "multi_post", rotation_group_code: group_code)
          sync_rotation_group_membership!(post)
        end
        post.post_activations.find_or_create_by!(active_date: Current.work_date)
      end
      flash_msg = "「#{group_code}」パターンへ揃えて、グループ全体（#{posts_in_group.size}カ所）を#{helpers.work_day_word}『必要』に変更しました！"
    end

    redirect_back fallback_location: posts_path, notice: flash_msg
  end

  private

  # ★ 追加：新規/編集フォームに、候補グループを追加入力できる空欄を
  # あらかじめ用意しておく(fields_forは既存レコード分しか描画しないため)
  def build_blank_rotation_options(post)
    2.times { post.post_rotation_options.build }
    # ★ 追加: 必要な資格の入力欄も1行ぶん空欄を用意する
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
      parts << "担当ポストがなくなったグループ「#{disbanded_names.join('」「')}」を削除しました。"
    end

    if regenerated_names.any?
      parts << "⚠️ グループ「#{regenerated_names.join('」「')}」の時間割を作り直しました(手動で調整していた内容はリセットされています)。"
    end

    if orphaned_staffs.any?
      parts << "⚠️ 以下のスタッフはどのグループにも所属しなくなりました：#{orphaned_staffs.map(&:name).join('、')}。" \
        "自動配置画面で「時間割作成」をやり直すか、グループ編集から配置先を割り当ててください。"
    end

    parts.join
  end

  # ★ 追加：ポスト編集画面で「新しい循環グループを作る」か「既存の循環グループに
  # 加入する」かを選べるようにするための材料を組み立てる
  def load_rotation_group_choices
    @existing_rotation_groups = RotationGroup.where(rotation_type: "multi_post").order(:name)
    @group_choice =
      if @post.rotation_type == "multi_post" && @existing_rotation_groups.exists?(name: @post.rotation_group_code)
        "existing"
      else
        "new"
      end
  end

  # ★ 追加：ポスト編集画面で選んだ配置タイプ/循環グループを、実際の
  # RotationGroupの所属(rotation_group_posts)へ即座に反映する。
  #
  # これをしないと、rotation_type/rotation_group_codeというポスト側の
  # フィールドは更新されても、実際にどのグループに所属しているかを表す
  # rotation_group_posts(ローテーショングループ一覧・時間割画面が実際に
  # 参照するデータ)は次回「一括生成」を実行するまで変わらないため、
  # 「編集して一覧に戻っても反映されていない」ように見えてしまっていた。
  def sync_rotation_group_membership!(post)
    # 🆕 例外専用ポストは通常のローテーション（RotationGroup）には一切
    # 所属させない。以前どこかのグループに入っていた場合はそこから外す。
    if post.exception_only?
      unlink_from_all_rotation_groups!(post)
      return
    end

    target_group = target_rotation_group_for(post)
    affected_groups = [ target_group ]

    # 対象グループ以外に残っている古いリンクは外し、古いコマも掃除する
    # (循環グループから抜けた/別グループへ移した場合の「脱退」に相当)
    RotationGroupPost.where(post_id: post.id).where.not(rotation_group_id: target_group.id).find_each do |stale_link|
      stale_group = stale_link.rotation_group
      # ★ 修正: 掃除するのは編集中の日付以降のコマだけ(過去の時間割は記録として残す)
      stale_group.schedule_slots.where(post_id: post.id, work_date: Current.work_date..).destroy_all
      stale_group.post_ids -= [ post.id ]

      # ★ 修正: 循環パターン(multi_post)は、今日たまたま誰も使っていない
      # (配置場所が1つも無い)だけで削除してしまうと、交代時間・巡回順序
      # などパターンの設定ごと消えてしまい、別の日に同じパターンへ戻した
      # ときに作り直しが必要になる。パターン同士は独立していて、今は空でも
      # 定義として残り続けるべきなので、multi_postは空になっても削除しない
      # (単独交代・固定配置の専用グループは、そのポスト1つと一体の存在で
      # 独立した「パターン」ではないため、従来通り空になれば削除する)。
      # 担当ポストが無くなったグループに残った休憩・待機のコマも、編集中の
      # 日付以降の分は消す(過去の時間割が残るグループは記録として削除しない)
      stale_group.schedule_slots.where(work_date: Current.work_date..).destroy_all if stale_group.posts.empty?

      if stale_group.posts.empty? && !stale_group.multi_post? && !stale_group.schedule_slots.exists?
        stale_group.destroy
      else
        affected_groups << stale_group
      end
    end

    target_group.post_ids |= [ post.id ] unless target_group.post_ids.include?(post.id)

    # ★ 注意：以前は「移った先にスタッフが誰もいなければ、脱退元グループの
    # スタッフをコピーして引き継ぐ」処理を入れていたが、同じスタッフが
    # 複数のRotationGroupに所属した状態で各グループが独立に時間割を生成する
    # ため、同じ時間帯に同じ人が別の配置場所へ二重に配置される事故が実際に
    # 発生した(各グループの生成処理は他グループの割り当てを一切考慮しない)。
    # そのため引き継ぎはせず、新規グループはスタッフ未設定のままにする。
    # スタッフの割り当てはグループ編集画面から手動で行う必要がある。

    # ★ 追加：加入/脱退した本人が関わるグループ(加入先・元々いたグループ)
    # だけ、その場で時間割を作り直す。無関係な他のグループには触れない。
    # スタッフがまだ割り当てられていない新規グループ等ではRotationScheduleGenerator#call
    # がfalseを返すだけで、エラーにはならない。
    affected_groups.uniq.each do |group|
      RotationScheduleGenerator.new(group, assignments: Current.work_day.assignments).call
    end
  end

  # 🆕 例外専用ポストへ変更された場合の「脱退」処理。所属していた
  # RotationGroupPostを全て外し、担当ポストがなくなったグループは削除する
  # (target_rotation_group_forの「対象グループ以外の古いリンクを外す」処理と
  # 同じ考え方だが、こちらは維持すべき「対象グループ」が存在しない)
  def unlink_from_all_rotation_groups!(post)
    RotationGroupPost.where(post_id: post.id).find_each do |link|
      group = link.rotation_group
      group.schedule_slots.where(post_id: post.id, work_date: Current.work_date..).destroy_all
      group.post_ids -= [ post.id ]
      next unless group.posts.empty?

      group.schedule_slots.where(work_date: Current.work_date..).destroy_all
      group.destroy unless group.schedule_slots.exists?
    end
  end

  # 「一括生成」(RotationScheduleGenerator.group_key_for /
  # find_or_create_group_for_cluster) と同じ命名規則で、このポストが
  # 今属するべきグループを見つける・無ければ作る。
  # - 循環グループでグループコードがあれば → そのコード名のグループ
  # - それ以外(単独交代・固定配置・コード未入力の循環グループ)→
  #   ポスト自身の名前を持つ単独グループ(一覧にも「単独」として表示される)
  def target_rotation_group_for(post)
    RotationGroup.for_post!(post)
  end

  def post_params
    params.require(:post).permit(
      :name,
      :required_count,
      :min_score,
      :rotation_type,
      :rotation_group_code,
      :rotation_group_id,
      :exception_only,
      post_rotation_options_attributes: [ :id, :rotation_type, :group_code, :_destroy ],
      post_qualification_requirements_attributes: [ :id, :qualification_id, :required_count, :_destroy ]
    )
  end
end
