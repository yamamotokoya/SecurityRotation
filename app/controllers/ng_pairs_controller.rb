class NgPairsController < ApplicationController
  def index
    @ng_pairs = NgPair.includes(:staff, :ng_staff).all
    @staffs = Staff.in_current_site
    @ng_pair = NgPair.new
  end

  def create
    @ng_pair = NgPair.new(ng_pair_params)
    if @ng_pair.save
      redirect_to ng_pairs_path, notice: "⚠️ NGペアを登録しました。"
    else
      @ng_pairs = NgPair.includes(:staff, :ng_staff).all
      @staffs = Staff.in_current_site
      flash.now[:alert] = @ng_pair.errors.full_messages.join(", ")
      render :index, status: :unprocessable_entity
    end
  end

  def destroy
    pair = NgPair.find(params[:id])
    pair.destroy
    redirect_to ng_pairs_path, notice: "🗑️ NGペアの設定を解除しました。"
  end

  private

  def ng_pair_params
    params.require(:ng_pair).permit(:staff_id, :ng_staff_id, :reason)
  end

end
