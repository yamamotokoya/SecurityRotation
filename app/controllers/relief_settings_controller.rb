# 休憩回しの登録(設定▾の中。ROADMAP 2-16)。休憩回しは現場全体のきまりなので、ローテーションの画面から分けた。
# - 休憩回しの範囲(Site#shared_relief): すべての配置場所に入る(標準)/ローテーションごと・配置場所ごとに付ける。選ぶとすぐ保存する
# - 交代ありの配置ごとの、休憩に入る休憩回し(Post#relief_rotation_group): 一覧を1つのフォームでまとめて保存する
# どちらも次に時間割を作るときから使う(作った時間割は変えない)。計算の決まりは SharedReliefScheduler の先頭。
# 配置場所・ローテーションは今の現場(Current.site)の分だけを読み書きする(ほかの現場の ID を送られても保存しない)
class ReliefSettingsController < ApplicationController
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

  # 交代ありの配置ごとの、休憩に入る休憩回し(まとめて保存。1つでも選べないものがあれば、どれも保存しない)。
  # params[:relief] = { 配置場所ID => ローテーションID(空は現場全体) }。今の現場の交代ありの配置だけを見る
  def update_posts
    load_relief_posts
    choices = params.fetch(:relief, {}).permit(*@relief_posts.map { |post| post.id.to_s }).to_h
    changed = @relief_posts.select do |post|
      next false unless choices.key?(post.id.to_s)

      post.relief_rotation_group_id = choices[post.id.to_s].presence
      post.relief_rotation_group_id_changed?
    end

    if changed.map(&:valid?).all?
      Post.transaction { changed.each(&:save!) }
      notice = changed.any? ? "休憩に入る休憩回しを保存しました。次に時間割を作るときから使います。" : "変更はありませんでした。"
      redirect_to relief_setting_path(anchor: "relief-posts"), notice: notice
    else
      flash.now[:alert] = Post::RELIEF_SCOPE_ERROR
      render :show, status: :unprocessable_entity
    end
  end

  private

  # 今の現場の交代ありの配置(例外専用は除く)と、それぞれの交代間隔・勤務時間(配置場所と同じ名前の班。RotationGroup.for_post!)
  def load_relief_posts
    @relief_posts = Post.for_rotation.where(rotation_type: "single_post").includes(:relief_rotation_group).order(:name).to_a
    @post_groups = RotationGroup.single_post.where(name: @relief_posts.map(&:name)).index_by(&:name)
    @relief_choices = Post.relief_rotation_choices
  end
end
