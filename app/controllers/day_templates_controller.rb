# 必要な配置場所の組み合わせの「ひな形」と、指定日からのコピー。
# 適用・コピーは、編集中の日付(Current.work_date)の「必要」設定を置き換える。
class DayTemplatesController < ApplicationController
  def index
    @day_templates = DayTemplate.includes(:posts).order(:name)
  end

  # 編集中の日付に必要な配置場所を、ひな形として保存する
  def create
    name = params.dig(:day_template, :name).to_s.strip
    if name.blank?
      redirect_back fallback_location: posts_path, alert: "ひな形の名前を入力してください。"
      return
    end

    template = DayTemplate.save_from_date!(name, Current.work_date)
    redirect_back fallback_location: posts_path,
      notice: "#{helpers.work_day_word}の必要な配置場所（#{template.posts.size}カ所）を、ひな形「#{template.name}」として保存しました。"
  rescue ActiveRecord::RecordInvalid => e
    redirect_back fallback_location: posts_path, alert: e.record.errors.full_messages.to_sentence
  end

  def update
    template = DayTemplate.find(params[:id])
    if template.update(name: params.dig(:day_template, :name))
      redirect_to day_templates_path, notice: "ひな形の名前を「#{template.name}」に変更しました。"
    else
      redirect_to day_templates_path, alert: template.errors.full_messages.to_sentence
    end
  end

  def destroy
    template = DayTemplate.find(params[:id])
    template.destroy
    redirect_to day_templates_path, notice: "ひな形「#{template.name}」を削除しました。"
  end

  def apply
    template = DayTemplate.find_by(id: params[:day_template_id])
    unless template
      redirect_back fallback_location: posts_path, alert: "適用するひな形を選んでください。"
      return
    end

    template.apply_to!(Current.work_date)
    redirect_back fallback_location: posts_path,
      notice: "ひな形「#{template.name}」を適用し、#{helpers.work_day_word}必要な配置場所を#{template.posts.size}カ所にしました。自動配置をやり直してください。"
  end

  # 指定日に必要だった配置場所を、編集中の日付にコピーする
  def copy_from_date
    source = Date.iso8601(params[:source_date].to_s)
    if source == Current.work_date
      redirect_back fallback_location: posts_path, alert: "コピー元に、編集中と同じ日付は選べません。"
      return
    end

    # コピー元がまだ決めていない日なら、基本の配置場所をコピーする(コピー元には書き込まない)
    entries = PostActivation.entries_with_base_on(source)
    PostActivation.replace_on!(Current.work_date, entries)
    redirect_back fallback_location: posts_path,
      notice: "#{helpers.japanese_date_label(source)}と同じ配置場所（#{entries.size}カ所）を、#{helpers.work_day_word}必要にしました。自動配置をやり直してください。"
  rescue ArgumentError # Date::Error も、長すぎる文字列の ArgumentError もまとめて受ける
    redirect_back fallback_location: posts_path, alert: "コピー元の日付を選んでください。"
  end
end
