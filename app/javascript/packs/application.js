// This file is automatically compiled by Webpack, along with any other files
// present in this directory. You're encouraged to place your actual application logic in
// a relevant structure within app/javascript and only use these pack files to reference
// that code so it'll be compiled.

import { Turbo } from "@hotwired/turbo-rails"

require("@rails/ujs").start()
Turbo.config.forms.mode = "off"
require("@rails/activestorage").start()
require("channels")
var moment = require('moment');

import '../src/sol_prices_charts'
import '../src/watch_buttons'
import '../src/chart_links'
import '../src/score_modal_trigger'

// Uncomment to copy all static images under ../images to the output folder and reference
// them with the image_pack_tag helper in views (e.g <%= image_pack_tag 'rails.png' %>)
// or the `imagePath` JavaScript helper below.
//
// const images = require.context('../images', true)
// const imagePath = (name) => images(name, true)

