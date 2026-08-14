class PostsController < ApplicationController
  before_action :set_post, only: %i[show edit update destroy]

  def index
    @posts = Post.all
  end

  def show
  end

  def new
    @post = Post.new
  end

  def edit
  end

  def create
    @post = Post.new(post_params)

    if @post.save
      redirect_to posts_path, notice: "配置場所「#{@post.name}」を作成しました。"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
  if @post.update(post_params)
    # return_to があればそこへ、なければデフォルト（例: posts_path）へリダイレクト
    redirect_to params[:return_to].presence || posts_path, notice: "ポスト情報を更新しました。"
  else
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