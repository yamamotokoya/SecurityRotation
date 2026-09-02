class PostsController < ApplicationController
  before_action :set_post, only: %i[show edit update destroy]

  def index
    @posts = Post.all
  end

  def show
  end

  def new
    @post = Post.new
    load_rotation_group_choices
  end

  def edit
    load_rotation_group_choices
  end

  def create
    @post = Post.new(post_params)

    if @post.save
      sync_rotation_group_membership!(@post)
      redirect_to posts_path, notice: "配置場所「#{@post.name}」を作成しました。"
    else
      load_rotation_group_choices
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
    render :edit, status: :unprocessable_entity
  end
end

  def destroy
    @post.destroy
    redirect_to posts_url, notice: "配置場所を削除しました。"
  end

  private

  def set_post
    @post = Post.find(params[:id])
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
    target_group = target_rotation_group_for(post)
    affected_groups = [ target_group ]
    vacated_staff_ids = []

    # 対象グループ以外に残っている古いリンクは外し、古いコマも掃除する
    # (循環グループから抜けた/別グループへ移した場合の「脱退」に相当)
    RotationGroupPost.where(post_id: post.id).where.not(rotation_group_id: target_group.id).find_each do |stale_link|
      stale_group = stale_link.rotation_group
      stale_group.schedule_slots.where(post_id: post.id).destroy_all
      stale_group.post_ids -= [ post.id ]
      vacated_staff_ids |= stale_group.staff_ids

      if stale_group.posts.empty?
        stale_group.destroy
      else
        affected_groups << stale_group
      end
    end

    target_group.post_ids |= [ post.id ] unless target_group.post_ids.include?(post.id)

    # ★ 追加：移った先のグループにまだ誰もスタッフがいない場合、直前まで
    # このポストを担当していたグループのスタッフをそのまま引き継ぐ。
    # これが無いと「単独→循環グループへの加入」では(既存グループに元々
    # スタッフがいるので)時間割が作られるのに、「循環グループ→単独交代」
    # では新規グループにスタッフが誰もおらず時間割が作られない、という
    # 非対称な挙動になっていた。抜けた元のグループのスタッフはそのまま
    # (奪うのではなくコピーして)残す＝両グループに所属してもOK。
    if target_group.staffs.empty? && vacated_staff_ids.any?
      target_group.staff_ids = vacated_staff_ids
    end

    # ★ 追加：加入/脱退した本人が関わるグループ(加入先・元々いたグループ)
    # だけ、その場で時間割を作り直す。無関係な他のグループには触れない。
    # スタッフがまだ割り当てられていない新規グループ等ではRotationScheduleGenerator#call
    # がfalseを返すだけで、エラーにはならない。
    affected_groups.uniq.each do |group|
      RotationScheduleGenerator.new(group, assignments: session[:assignments]).call
    end
  end

  # 「一括生成」(RotationScheduleGenerator.group_key_for /
  # find_or_create_group_for_cluster) と同じ命名規則で、このポストが
  # 今属するべきグループを見つける・無ければ作る。
  # - 循環グループでグループコードがあれば → そのコード名のグループ
  # - それ以外(単独交代・固定配置・コード未入力の循環グループ)→
  #   ポスト自身の名前を持つ単独グループ(一覧にも「単独」として表示される)
  def target_rotation_group_for(post)
    type = post.rotation_type.presence || "multi_post"
    code = post.rotation_group_code.presence
    name = (type == "multi_post" && code.present?) ? code : post.name

    RotationGroup.find_or_create_by!(name: name) do |g|
      g.rotation_type = type
      g.start_time = Time.zone.parse("08:00")
      g.end_time = Time.zone.parse("17:00")
      g.slot_duration_minutes = 30
    end
  end

  def post_params
    params.require(:post).permit(
      :name,
      :required_count,
      :min_score,
      :rotation_type,
      :rotation_group_code,
      :rotation_group_id
    )
  end
end
