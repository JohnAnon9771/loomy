# frozen_string_literal: true

require 'test_helper'

class SourceCacheTest < Minitest::Test
  BASE = 'test/assets/base.png' # 500x500
  TRIMMABLE = 'test/assets/trim_test_source.png' # 500x500, 100x100 of content
  WHITE_ON_TRANSPARENT = 'test/assets/trim_white_on_transparent.png' # the same, in white
  ROTATED = 'test/assets/exif_rotated.jpg' # 200x100 of pixels, upright 100x200

  def setup
    @sources = Loomy::Render::SourceCache.new
  end

  def test_reads_dimensions_without_decoding
    assert_equal [500, 500], @sources.dimensions(BASE)
  end

  def test_dimensions_are_the_upright_ones
    assert_equal [100, 200], @sources.dimensions(ROTATED)
  end

  def test_missing_source_raises_a_loomy_error
    error = assert_raises(Loomy::SourceNotFound) { @sources.dimensions('test/assets/nope.png') }

    assert_match(/nope\.png/, error.message)
  end

  def test_trim_bounds_are_the_content_extent
    assert_equal [200, 200, 100, 100], @sources.trim_bounds(TRIMMABLE)
  end

  # Trimming is a full pixel scan. bounds_of and a `trim: true` layer on the
  # same source must not pay for it twice.
  def test_trim_bounds_are_scanned_once_per_path
    first = @sources.trim_bounds(TRIMMABLE)

    assert_same first, @sources.trim_bounds(TRIMMABLE)
  end

  # Two modes are two scans with two answers, so caching by path alone would
  # serve the second caller whatever the first happened to ask for.
  def test_each_mode_is_cached_and_scanned_separately
    alpha = @sources.trim_bounds(WHITE_ON_TRANSPARENT, :alpha)
    colour = @sources.trim_bounds(WHITE_ON_TRANSPARENT, :color)

    assert_equal [200, 200, 100, 100], alpha
    assert_equal [0, 0, 500, 500], colour
    assert_same alpha, @sources.trim_bounds(WHITE_ON_TRANSPARENT, :alpha)
  end

  # Different answer from a missing file, and a caller mapping this to a status
  # code needs the two apart: nothing to read there, against something to read
  # that is not a usable image.
  def test_a_file_that_is_not_an_image_raises_invalid_source
    error = assert_raises(Loomy::InvalidSource) { @sources.dimensions('Gemfile') }

    assert_equal 'Gemfile', error.path
    assert_kind_of Vips::Error, error.cause
  end

  # The measurement pass scans pixels for a trim, so a truncated source fails
  # here rather than surviving to the write.
  def test_a_truncated_source_raises_invalid_source_when_scanned
    path = truncated_copy

    error = assert_raises(Loomy::InvalidSource) { @sources.trim_bounds(path) }

    assert_equal path, error.path
  end

  def test_reports_the_libvips_loader_behind_a_path
    assert_equal 'pngload', @sources.loader_name(BASE)
    assert_equal 'jpegload', @sources.loader_name(ROTATED)
  end

  # The rescue this replaces wrapped the whole method, so an unopenable file came
  # back as "no loader" and the real failure resurfaced later, past the point
  # where anything still knew which file it was.
  def test_an_unopenable_source_is_not_reported_as_having_no_loader
    assert_raises(Loomy::InvalidSource) { @sources.loader_name('Gemfile') }
  end

  # A handle cannot change access mode once it is open, so a permission that
  # arrives late has to be ignored rather than half-applied.
  def test_streaming_cannot_be_granted_to_an_already_open_source
    @sources.dimensions(BASE)
    @sources.allow_streaming([BASE].to_set)

    # Random access is what makes a second read legal; under :sequential this
    # raises Vips::Error.
    @sources.oriented(BASE).avg
    @sources.oriented(BASE).avg
  end

  # Withdrawn after layout has opened the handle to measure it: the handle is
  # replaced rather than kept at the mode it opened with.
  def test_withdrawn_streaming_reopens_the_source
    @sources.allow_streaming([BASE].to_set)
    streamed = @sources.oriented(BASE)
    @sources.withdraw_streaming([BASE].to_set)

    refute_same streamed, @sources.oriented(BASE)
  end

  # A stream cannot be opened twice in general, but libvips rewinds one whose
  # pixels nobody has asked for yet, and that is the only state it is in here.
  def test_a_stream_measured_while_streaming_can_be_withdrawn
    bytes = File.binread('test/assets/base_large.png')
    offset = 0
    stream = Vips::SourceCustom.new
    stream.on_read { |length| bytes.byteslice(offset, length).to_s.tap { |piece| offset += piece.bytesize } }
    @sources.allow_streaming([stream].to_set)
    @sources.dimensions(stream)
    @sources.withdraw_streaming([stream].to_set)

    # Two different reads: libvips caches an operation's result.
    @sources.oriented(stream).avg
    @sources.oriented(stream).max
  end

  # An image is the caller's handle; nothing about it is reopened or changed.
  def test_an_opened_image_is_used_as_given
    image = Vips::Image.new_from_file(BASE)

    assert_same image, @sources.oriented(image)
    assert_equal [500, 500], @sources.dimensions(image)
  end

  def test_an_opened_image_still_has_its_orientation_applied
    assert_equal [100, 200], @sources.dimensions(Vips::Image.new_from_file(ROTATED))
  end

  def test_a_broken_stream_is_found_by_reading_its_own_handle_again
    bytes = File.binread(BASE)
    stream = Vips::Source.new_from_memory(bytes.byteslice(0, bytes.bytesize / 2))
    @sources.dimensions(BASE)
    @sources.dimensions(stream)

    assert_same stream, @sources.undecodable_source
  end
end
