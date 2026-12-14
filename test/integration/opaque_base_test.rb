# frozen_string_literal: true

require 'test_helper'

# An opaque file layer covering the whole canvas is composed onto directly,
# instead of first being composited over a transparent background. The pixels
# must not move; only the pass is saved.
class OpaqueBaseTest < Minitest::Test
  # Records whether each composite started from an opaque base, without
  # changing what it returns.
  module BaseSpy
    class << self
      attr_accessor :bases
    end

    def take(...)
      super.tap { |base| BaseSpy.bases&.push(!base.nil?) }
    end
  end
  Loomy::Render::OpaqueBase.prepend(BaseSpy)

  PHOTO = File.join(TestHelper::TMP_DIR, 'opaque_base_photo.jpg')
  OVERLAY = 'test/assets/overlay.png'

  def setup
    FileUtils.mkdir_p(TestHelper::TMP_DIR)
    BaseSpy.bases = []
    return if File.exist?(PHOTO)

    xyz = Vips::Image.xyz(300, 200)
    bands = [xyz.extract_band(0) * 255 / 300, xyz.extract_band(1) * 255 / 200, (xyz.extract_band(0) * 7) % 256]
    bands[0].bandjoin(bands[1..]).cast(:uchar).copy(interpretation: :srgb).write_to_file(PHOTO, Q: 95)
  end

  def teardown = BaseSpy.bases = nil

  def test_a_lone_opaque_source_comes_back_unchanged_with_an_alpha_band
    image = Loomy.generate(size: [300, 200]) { layer PHOTO }

    assert_equal [true], BaseSpy.bases
    assert_equal 4, image.bands
    assert_equal 0, (image - Vips::Image.new_from_file(PHOTO).bandjoin(255)).abs.max
  end

  def test_layers_on_an_opaque_base_render_as_on_a_transparent_canvas
    [[:over, false], [:multiply, true]].each do |blend, premultiplied|
      image = Loomy.generate(size: [300, 200], premultiplied: premultiplied) do
        layer PHOTO
        layer OVERLAY, x: 40, y: -20, width: 180, blend: blend
      end

      expected = on_transparent(blend, premultiplied)

      assert_equal 0, (image - expected).abs.max, "#{blend}, premultiplied: #{premultiplied}"
    end
    assert_equal [true, true], BaseSpy.bases
  end

  def test_only_a_plain_opaque_layer_over_the_whole_canvas_is_a_base
    {
      'a source with alpha' => proc { layer OVERLAY, width: 300, height: 200, fit: :stretch },
      'an offset layer' => proc { layer PHOTO, x: 1 },
      'a faded layer' => proc { layer PHOTO, opacity: 0.5 },
      'a blended layer' => proc { layer PHOTO, blend: :multiply },
      'a smaller layer' => proc { layer PHOTO, width: 150 }
    }.each do |name, body|
      BaseSpy.bases = []
      Loomy.generate(size: [300, 200], &body)

      assert_equal [false], BaseSpy.bases, name
    end
  end

  private

  def on_transparent(blend, premultiplied)
    loader = Loomy::Render::SourceLoader.new(Loomy::Render::SourceCache.new)
    overlay = loader.load(OVERLAY, Loomy::Render::Target.new(width: 180, height: 180, fit: :contain, box: [180, nil]))
    Loomy::Render::Compositor.transparent(300, 200).composite(
      [Vips::Image.new_from_file(PHOTO).bandjoin(255), overlay], [:over, blend],
      x: [0, 40], y: [0, -20], premultiplied: premultiplied
    )
  end
end
