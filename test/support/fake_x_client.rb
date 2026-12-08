# frozen_string_literal: true

class FakeXClient
  attr_reader :posts

  def initialize(configured: true, error: nil)
    @configured = configured
    @error = error
    @posts = []
  end

  def configured?
    @configured
  end

  def create_post(text:, in_reply_to: nil)
    raise @error if @error

    @posts << { text: text, in_reply_to: in_reply_to }
    "x-#{@posts.size}"
  end
end
