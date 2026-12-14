# frozen_string_literal: true

require 'test_helper'

# A layer drawn from something other than a path: a Vips::Image the caller
# already opened, or a Vips::Source the cache opens once. The case they exist
# for is a body still downloading, so most of these feed a Vips::SourceCustom a
# chunk at a time, the way an HTTP client hands one over.
class OpenedSourceTest < Minitest::Test
  BASE = 'test/assets/base.png' # 500x500, opaque
  ART = 'test/assets/overlay_large.png' # 2000x2000, with alpha
  LARGE = 'test/assets/base_large.png' # 4200x4800, 87 KB
  ROTATED = 'test/assets/exif_rotated.jpg' # 200x100 of pixels, upright 100x200

  # Bytes handed over a few KB at a time, recording how many have gone.
  class Body
    attr_reader :served

    def initialize(bytes, chunk: 4096)
      @bytes = bytes
      @chunk = chunk
      @served = 0
    end

    def source
      Vips::SourceCustom.new.tap { |source| source.on_read { |length| read(length) } }
    end

    private

    def read(length)
      piece = @bytes.byteslice(@served, [length, @chunk].min) || ''
      @served += piece.bytesize
      piece
    end
  end

  def test_a_stream_fed_in_chunks_renders_the_same_pixels_as_its_file
    body = Body.new(File.binread(ART))

    from_stream = blob { layer body.source, width: 300, x: 20, y: 20 }
    from_file = blob { layer ART, width: 300, x: 20, y: 20 }

    assert_equal 0, (from_stream - from_file).abs.max
    assert_equal File.size(ART), body.served
  end

  # What lets layout run while the rest of a download is on its way.
  def test_measuring_a_stream_reads_only_its_header
    body = Body.new(File.binread(LARGE))

    layout = Loomy.measure(size: [400, 400]) { layer body.source, width: 420, name: :art }

    assert_equal [420, 480], [layout.fetch(:art).width, layout.fetch(:art).height]
    assert_operator body.served, :<, 16 * 1024
  end

  # Two layers read it twice, which a stream allows only once it is decoded
  # whole -- the access plan's call, the same as for a path.
  def test_a_stream_behind_two_layers_is_decoded_once_and_read_twice
    stream = Body.new(File.binread(BASE)).source

    from_stream = blob do
      layer stream
      layer stream, width: 100, x: 10, y: 10
    end
    from_file = blob do
      layer BASE
      layer BASE, width: 100, x: 10, y: 10
    end

    assert_equal 0, (from_stream - from_file).abs.max
  end

  def test_an_image_the_caller_opened_renders_like_its_file
    image = Vips::Image.new_from_file(ART)

    from_image = blob { layer image, width: 300 }
    from_file = blob { layer ART, width: 300 }

    assert_equal 0, (from_image - from_file).abs.max
  end

  # A JPEG from a path shrinks on load, which reopens the file. A stream cannot
  # be reopened, so it decodes in full and is resized: different arithmetic,
  # the same size and orientation.
  def test_a_jpeg_stream_is_oriented_and_resized_without_shrink_on_load
    stream = Body.new(File.binread(ROTATED)).source

    image = Loomy.generate(size: [50, 100]) { layer stream, width: 50 }

    assert_equal [50, 100], [image.width, image.height]
    assert_operator image.avg, :>, 0
  end

  def test_a_truncated_stream_is_invalid_source_naming_the_stream
    bytes = File.binread(ART)
    stream = Body.new(bytes.byteslice(0, bytes.bytesize / 2)).source

    error = assert_raises(Loomy::InvalidSource) do
      Loomy.to_blob('.png', size: [400, 400]) { layer stream, width: 300 }
    end

    assert_same stream, error.source
    assert_nil error.path
    assert_match(/a Vips::SourceCustom/, error.message)
  end

  # Header bytes that are not an image fail as the stream is opened, which is
  # during layout.
  def test_a_stream_that_is_not_an_image_is_invalid_source
    stream = Body.new(File.binread('Gemfile')).source

    error = assert_raises(Loomy::InvalidSource) { Loomy.measure(size: [10, 10]) { layer stream } }

    assert_same stream, error.source
  end

  # The stream cannot be reopened to ask whether it decodes, so its own handle
  # is read again; that must not turn a refused write into a broken source.
  def test_a_bad_write_option_is_not_blamed_on_a_healthy_stream
    stream = Body.new(File.binread(ART)).source

    assert_raises(Loomy::EncodeError) do
      Loomy.to_blob('.png', size: [400, 400], not_an_option: 1) { layer stream, width: 300 }
    end
  end

  def test_an_image_that_will_not_decode_is_named_by_its_class
    bytes = File.binread(ART)
    image = Vips::Image.new_from_buffer(bytes.byteslice(0, bytes.bytesize / 2), '', fail_on: :truncated)

    error = assert_raises(Loomy::InvalidSource) do
      Loomy.to_blob('.png', size: [400, 400]) { layer image, width: 300 }
    end

    assert_same image, error.source
    assert_match(/a Vips::Image/, error.message)
  end

  private

  def blob(&)
    Vips::Image.new_from_buffer(Loomy.to_blob('.png', size: [400, 400], &), '')
  end
end
