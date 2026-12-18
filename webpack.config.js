const path = require('path')
const webpack = require('webpack')
const { VueLoaderPlugin } = require('vue-loader')

const mode = process.env.NODE_ENV === 'production' || process.env.RAILS_ENV === 'production' ? 'production' : 'development'

const entries = [
  'application',
  'account_authority_histories/index',
  'clusters/cluster_numbers_component',
  'clusters/cluster_performance_stats_component',
  'commission_histories/index',
  'data_centers/data_center_charts',
  'data_centers/map_component',
  'epochs/epoch_stats_component',
  'navigations/network_buttons',
  'navigations/validator_searcher_bar',
  'navigations/validator_searcher_btn',
  'ping_things/index',
  'ping_things/stats_bar',
  'policies/policies_index',
  'policies/policy',
  'software_versions/software_versions_component',
  'sol_prices/historical_sol_prices_component',
  'sol_prices/sol_price_component',
  'stake_accounts/index',
  'transactions/transactions_stats_component',
  'validators/circulating_supply',
  'validators/components/validator_score_modal',
  'validators/validator_details',
  'validators/validators_map'
]

module.exports = {
  mode,
  devtool: 'source-map',
  entry: Object.fromEntries(
    entries.map((name) => [name, path.resolve(__dirname, 'app/javascript/packs', `${name}.js`)])
  ),
  output: {
    filename: '[name].js',
    chunkFilename: '[name]-[contenthash].digested.js',
    sourceMapFilename: '[file].map',
    path: path.resolve(__dirname, 'app/assets/builds'),
    publicPath: '/assets/',
    clean: { keep: /(\.keep|\.css)$/ }
  },
  resolve: {
    extensions: ['.vue', '.mjs', '.js', '.json'],
    modules: [
      path.resolve(__dirname, 'app/javascript'),
      path.resolve(__dirname, 'app/assets/images'),
      'node_modules'
    ],
    alias: {
      vue$: 'vue/dist/vue.esm.js'
    }
  },
  module: {
    rules: [
      {
        test: /\.vue$/,
        loader: 'vue-loader'
      },
      {
        test: /\.m?js$/,
        exclude: /node_modules/,
        use: 'babel-loader'
      },
      {
        test: /\.mjs$/,
        include: /node_modules/,
        type: 'javascript/auto',
        resolve: { fullySpecified: false }
      },
      {
        test: /\.(png|jpe?g|gif|svg|ico|tiff|eot|otf|ttf|woff2?)$/i,
        type: 'asset/resource',
        generator: {
          filename: '[name]-[contenthash].digested[ext]'
        }
      }
    ]
  },
  optimization: {
    moduleIds: 'deterministic'
  },
  performance: {
    hints: false
  },
  plugins: [
    new VueLoaderPlugin(),
    new webpack.optimize.LimitChunkCountPlugin({ maxChunks: 1 })
  ]
}
