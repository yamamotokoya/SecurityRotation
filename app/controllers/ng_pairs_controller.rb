class NgPairsController < ApplicationController
  def index
    @ng_pairs = NgPair.includes(:staff, :ng_staff).all
    @staffs = Staff.in_current_site
    @ng_pair = NgPair.new
  end

  def create
    @ng_pair = NgPair.new(ng_pair_params)
    if return_staff
      if @ng_pair.save
        redirect_to edit_staff_path(return_staff), notice: "⚠️ NGペアを登録しました。"
      else
        redirect_to edit_staff_path(return_staff), alert: @ng_pair.errors.full_messages.join(", ")
      end
    elsif @ng_pair.save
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
    redirect_to return_staff ? edit_staff_path(return_staff) : ng_pairs_path, notice: "🗑️ NGペアの設定を解除しました。"
  end

  private

  # スタッフの編集画面から登録・解除したときは、その画面に戻す
  def return_staff
    return @return_staff if defined?(@return_staff)

    @return_staff = params[:return_to_staff_id].presence && Staff.in_current_site.find_by(id: params[:return_to_staff_id])
  end

  def ng_pair_params
    params.require(:ng_pair).permit(:staff_id, :ng_staff_id, :reason)
  end

end
