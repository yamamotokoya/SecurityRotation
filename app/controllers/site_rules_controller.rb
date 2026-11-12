# 現場のルール(今の現場の Site#rules_text)を書く・直す画面。くわしい仕様は Site の先頭。
# 使えるのは、この現場を使えるログインした人(管理者と現場の責任者)。今の現場(Current.site)は
# ログインした人が触れる現場の中からしか選ばれないので、ほかの現場・ほかの会社のルールは開けない。
# スタッフは書けず、共有リンクの画面(SharedSchedulesController)で読むだけ。
class SiteRulesController < ApplicationController
  def edit
    @site = Current.site
  end

  # restore=1 のときは、1つ前の文章に戻す(戻す前の文章は、こんどは1つ前の文章として残る)
  def update
    @site = Current.site
    if params[:restore].present?
      return redirect_to(edit_site_rule_path, alert: "戻せる文章がありません。") if @site.rules_previous_text.blank?

      if @site.update(rules_text: @site.rules_previous_text)
        redirect_to edit_site_rule_path, notice: "現場のルールを1つ前の文章に戻しました。"
      else
        redirect_to edit_site_rule_path, alert: "1つ前の文章に戻せませんでした。#{@site.errors.full_messages.to_sentence}"
      end
    elsif (text = submitted_rules_text).nil?
      # 文章の欄が送られてこない(画面を通さない送信など)ときは、消さずに編集画面へ戻す
      redirect_to edit_site_rule_path, alert: "ルールの文章が送られてきませんでした。もう一度保存してください。"
    elsif @site.update(rules_text: text)
      redirect_to edit_site_rule_path, notice: "現場のルールを保存しました。"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  # site[rules_text] だけを受け取る。形が違う(site が文字列など)・欄が無いときは nil
  def submitted_rules_text
    site_params = params[:site]
    return nil unless site_params.is_a?(ActionController::Parameters) && site_params.key?(:rules_text)

    site_params.permit(:rules_text)[:rules_text].to_s
  end
end
