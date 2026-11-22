# 休憩回しの登録(設定▾の中。ROADMAP 2-16)。休憩回しは現場全体のきまりなので、ローテーションの画面から分けた。
# - 休憩回しの範囲(Site#shared_relief): すべての配置場所に入る(標準)/ローテーションごと・配置場所ごとに付ける。選ぶとすぐ保存する
# - ローテーションの休憩回しが入る配置場所(Post#relief_rotation_group): ローテーションごとに交代ありの配置をチェックし、
#   1つのフォームでまとめて保存する(どこにもチェックしない配置場所は現場全体。ふだんは畳んでおく欄)
# どちらも次に時間割を作るときから使う(作った時間割は変えない)。計算の決まりは SharedReliefScheduler の先頭。
# 配置場所・ローテーションは今の現場(Current.site)の分だけを読み書きする(ほかの現場の ID を送られても保存しない)
class ReliefSettingsController < ApplicationController
  RELIEF_ONE_ROTATION_ERROR = "1つの配置場所に入れるのは、1つのローテーションの休憩回しだけです。どれか1つにチェックしてください".freeze

  def show
    load_relief_posts
  end

  # 休憩回しの範囲(現場ごと)。すべての配置場所に入るか(標準)、ローテーションごと・配置場所ごとに付けるか
  def update
    shared = params[:shared_relief] == "1"
    Current.site.update!(shared_relief: shared)
    mode = shared ? "すべての配置場所に入る" : "ローテーションごと・配置場所ごとに付ける"
    redirect_to relief_setting_path(anchor: "relief-mode"), notice: "休憩回しの範囲を「#{mode}」にしました。次に時間割を作るときから使います。"
  end

  # ローテーションの休憩回しが入る配置場所(まとめて保存。1つでも保存できないものがあれば、どれも保存しない)。
  # params[:relief] = { 配置場所ID => [ローテーションID, ...] }。チェックしたローテーションが1つならそのローテーション、
  # 無ければ現場全体(画面は配置場所ごとに空の値を先に送る)。2つ以上は保存しない(1つの配置場所に付けられるのは1つ)。
  # 今の現場の交代ありの配置だけを見る。ローテーションが今の現場のものかは Post の検証で確かめる
  def update_posts
    load_relief_posts
    keys = @relief_posts.map { |post| post.id.to_s }
    choices = params.fetch(:relief, {}).permit(*keys, keys.index_with { [] }).to_h
    @relief_checked = {}
    changed = @relief_posts.select do |post|
      next false unless choices.key?(post.id.to_s)

      ids = Array(choices[post.id.to_s]).compact_blank.uniq
      @relief_checked[post.id] = ids.map(&:to_i)
      next true if ids.size > 1

      post.relief_rotation_group_id = ids.first
      post.relief_rotation_group_id_changed?
    end
    # 2つ以上にチェックした配置場所(検証より先に見る。valid? はエラーを消すため)
    doubled = changed.select { |post| @relief_checked[post.id].size > 1 }

    if doubled.none? && changed.map(&:valid?).all?
      Post.transaction { changed.each(&:save!) }
      notice = changed.any? ? "休憩回しが入る配置場所を保存しました。次に時間割を作るときから使います。" : "変更はありませんでした。"
      flash[:relief_posts_open] = true
      redirect_to relief_setting_path(anchor: "relief-posts"), notice: notice
    else
      doubled.each { |post| post.errors.add(:base, RELIEF_ONE_ROTATION_ERROR) }
      flash.now[:alert] = doubled.any? ? RELIEF_ONE_ROTATION_ERROR : Post::RELIEF_SCOPE_ERROR
      render :show, status: :unprocessable_entity
    end
  end

  private

  # 今の現場の交代ありの配置(例外専用は除く)と、それぞれの交代間隔・勤務時間(配置場所と同じ名前の班。RotationGroup.for_post!)
  def load_relief_posts
    @relief_posts = Post.for_rotation.where(rotation_type: "single_post").includes(:relief_rotation_group).order(:name).to_a
    @post_groups = RotationGroup.single_post.where(name: @relief_posts.map(&:name)).index_by(&:name)
    @relief_rotations = RotationGroup.multi_post.order(:name).to_a
  end
end
