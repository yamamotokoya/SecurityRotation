// 「会社に頼む」ための1枚(/for-company)だけで読む。紹介ページの見た目(layouts/landing)は
// 管理画面の JavaScript(Turbo など)を読まないので、印刷のボタンの Stimulus だけをここで動かす
import { Application } from "@hotwired/stimulus"
import PrintController from "controllers/print_controller"

Application.start().register("print", PrintController)
