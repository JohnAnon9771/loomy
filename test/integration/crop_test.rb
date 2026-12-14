# frozen_string_literal: true

require 'test_helper'

class CropTest < Minitest::Test
  # trim_test_source.png: 500x500 transparent with a 100x100 opaque red square
  # at 200,200 (pinned in test/fixtures_test.rb).
  SOURCE = 'test/assets/trim_test_source.png'
  RED = [255, 0, 0, 255].freeze
  CLEAR = [0, 0, 0, 0].freeze

  def test_a_crop_draws_exactly_the_region_at_its_own_size
    image = Loomy.generate { layer SOURCE, crop: [150, 150, 100, 100] }

    assert_equal [100, 100], [image.width, image.height]
    assert_equal CLEAR, image.getpoint(49, 49).map(&:to_i)
    assert_equal RED, image.getpoint(50, 50).map(&:to_i)
    assert_equal RED, image.getpoint(99, 99).map(&:to_i)
  end

  def test_a_bounds_is_accepted_and_reaches_the_same_pixels
    array = Loomy.generate { layer SOURCE, crop: [150, 150, 100, 100] }
    bounds = Loomy.generate { layer SOURCE, crop: Loomy::Bounds.new(x: 150, y: 150, width: 100, height: 100) }

    assert_equal 0, (array - bounds).abs.max
  end

  # The crop is the layer's intrinsic size, so fit works on the region rather
  # than on the whole file: contain into 50x25 scales the 100x100 crop to 25x25.
  def test_fit_applies_to_the_cropped_region
    image = Loomy.generate { layer SOURCE, crop: [200, 200, 100, 100], width: 50, height: 25 }

    assert_equal [25, 25], [image.width, image.height]
    assert_equal RED, image.getpoint(12, 12).map(&:to_i)
  end

  def test_measure_reports_the_cropped_frame
    frames = Loomy.measure { layer SOURCE, crop: [0, 0, 300, 120], width: 150, name: :art }

    assert_equal [150, 60], [frames.fetch(:art).width, frames.fetch(:art).height]
  end

  # Coordinates are in the upright image: exif_rotated.jpg is 200x100 of pixels
  # tagged orientation 6, so 100x200 once applied, and a region 100 wide and
  # 150 tall only fits the upright way round.
  def test_the_region_is_in_upright_coordinates
    image = Loomy.generate { layer 'test/assets/exif_rotated.jpg', crop: [0, 50, 100, 150] }

    assert_equal [100, 150], [image.width, image.height]
  end

  # A crop needs no scan, so the single-pass entry points can still stream the
  # source. A JPEG is the format that refuses an out-of-order read.
  def test_a_cropped_source_renders_in_a_single_pass
    blob = Loomy.to_blob('.png') do
      layer 'test/assets/exif_rotated.jpg', crop: [10, 20, 60, 80], width: 30
    end
    image = Vips::Image.new_from_buffer(blob, '')

    assert_equal [30, 40], [image.width, image.height]
  end

  def test_a_region_running_off_the_source_is_refused
    error = assert_raises(Loomy::LayoutError) { Loomy.generate { layer SOURCE, crop: [450, 0, 100, 100] } }

    assert_match(/runs outside/, error.message)
  end

  def test_malformed_regions_are_refused_as_declared
    [[0, 0, 100], [0, 0, 0, 10], [-1, 0, 10, 10], [0, 0, 10.5, 10], '0,0,10,10', :center].each do |crop|
      assert_raises(Loomy::InvalidValue, "expected #{crop.inspect} to be refused") do
        Loomy.generate { layer SOURCE, crop: crop }
      end
    end
  end

  def test_crop_and_trim_together_are_refused
    error = assert_raises(Loomy::InvalidValue) { Loomy.generate { layer SOURCE, crop: [0, 0, 10, 10], trim: true } }

    assert_match(/trim/, error.message)
  end

  def test_a_crop_on_a_source_without_pixels_of_its_own_is_refused
    assert_raises(Loomy::InvalidValue) do
      Loomy.generate(size: [10, 10]) { layer solid: '#fff', crop: [0, 0, 5, 5] }
    end
  end
end
