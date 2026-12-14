# frozen_string_literal: true

require 'test_helper'

class BackgroundTest < Minitest::Test
  def test_the_result_is_flattened_onto_the_background
    image = Loomy.generate(size: [20, 10], background: '#00ff00') do
      layer solid: '#ff0000', width: 10, height: 10
    end

    assert_equal 3, image.bands
    assert_equal [255, 0, 0], image.getpoint(5, 5).map(&:to_i)
    assert_equal [0, 255, 0], image.getpoint(15, 5).map(&:to_i)
  end

  def test_translucent_pixels_blend_with_the_background
    image = Loomy.generate(size: [10, 10], background: [255, 255, 255]) do
      layer solid: '#000000', width: 10, height: 10, opacity: 0.5
    end

    assert_in_delta 128, image.getpoint(5, 5).first, 1
  end

  # A source with no alpha of its own comes out without one when nothing is
  # left uncovered, which is what writing it to a format with alpha should give.
  def test_an_opaque_source_keeps_its_pixels_and_loses_the_alpha_band
    plain = Loomy.generate { layer 'test/assets/exif_rotated.jpg' }
    flat = Loomy.generate(background: '#000') { layer 'test/assets/exif_rotated.jpg' }

    assert_equal [4, 3], [plain.bands, flat.bands]
    assert_equal 0, (plain.extract_band(0, n: 3) - flat).abs.max
  end

  # The flattened result has to read the same whichever way alpha was carried
  # while compositing; it is a no-op on opaque pixels under both.
  def test_premultiplied_renders_flatten_like_straight_ones
    images = [false, true].map do |premultiplied|
      Loomy.generate(size: [10, 10], background: '#fff', premultiplied: premultiplied) do
        layer solid: '#336699', width: 10, height: 10
      end
    end

    assert_equal 0, (images[0] - images[1]).abs.max
  end

  def test_render_and_to_blob_honour_it_too
    blob = Loomy.to_blob('.png', size: [4, 4], background: '#fff') { layer solid: '#000', width: 2, height: 2 }

    assert_equal 3, Vips::Image.new_from_buffer(blob, '').bands
  end

  def test_a_translucent_background_is_refused
    assert_raises(Loomy::InvalidValue) do
      Loomy.generate(size: [4, 4], background: '#ffffff80') { layer solid: '#000', width: 2, height: 2 }
    end
  end

  def test_an_unparseable_background_is_refused_as_declared
    assert_raises(Loomy::InvalidColor) { Loomy.measure(background: 'white') { layer solid: '#000', width: 2, height: 2 } }
  end
end
