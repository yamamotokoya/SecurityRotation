# 運営者だけが見る申し込みの一覧(/numbers/signups。2026-11-29 作り手の声)。
# 数字の画面(/numbers)では数しか分からないので、どの会社がどこまで進んで止まっているか、
# 届いた法人の申し込みの中身を、1件ずつ見る。お客さんの配置・スタッフなどの中身は出さない(申し込みの情報だけ)。
# - 個人の申し込み: /signup から作られた会社(試用の終わる日を持つ。見本の会社は入れない)。新しい順に LIMIT 件
# - 法人の申し込み: /apply から届いた CorporateApplication。新しい順に LIMIT 件
# - どちらも「来た元」(はじめて来たときの入口。FirstTouch の先頭)を出す。分からないときは「不明」
# - 自分で試した申し込みには「テスト」の印(test_marked)を付ける。印の付いた分は数字の画面の数から外す。
#   消さずに印だけなので、もう一度押せば外れる。ボタンが付けたいほうの値(test_marked)を送るので、二度押ししても同じになる
class OperatorSignupsController < ApplicationController
  include OperatorOnly

  LIMIT = 100

  def index
    @organizations = Organization.where.not(trial_ends_at: nil).without_demos.includes(:users, :sites)
                                 .order(created_at: :desc, id: :desc).limit(LIMIT).to_a
    @progress = Funnel.progress_for(@organizations)
    @applications = CorporateApplication.order(created_at: :desc, id: :desc).limit(LIMIT).to_a
  end

  def mark_organization
    organization = Organization.where.not(trial_ends_at: nil).without_demos.find(params[:id])
    organization.update!(test_marked: marked_param)
    redirect_to operator_signups_path(anchor: "organization-#{organization.id}")
  end

  def mark_application
    application = CorporateApplication.find(params[:id])
    application.update!(test_marked: marked_param)
    redirect_to operator_signups_path(anchor: "application-#{application.id}")
  end

  private

  def marked_param = ActiveModel::Type::Boolean.new.cast(params[:test_marked]) || false
end
