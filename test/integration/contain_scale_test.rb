# frozen_string_literal: true

require 'test_helper'

# A :contain frame is its box's contain size, rounded. Resampling into the
# rounded size again can change which axis binds, and with it the scale: a
# 4200x4800 source into 1091x1246 binds on height (scale 0.25958, 1090.3 wide,
# so 1090x1246), but into 1090x1246 it binds on width (0.25952). The frame is
# the same either way; the art inside it is drawn 0.02% smaller, which fine
# detail shows.
class ContainScaleTest < Minitest::Test
  SOURCE = File.join(TestHelper::TMP_DIR, 'contain_scale_stripes.png')

  # Generated rather than committed: fine vertical stripes are what makes a
  # 0.02% scale difference visible, and no committed asset has them.
  def setup
    FileUtils.mkdir_p(TestHelper::TMP_DIR)
    return if File.exist?(SOURCE)

    stripes = (Vips::Image.xyz(4200, 4800).extract_band(0) % 7 * 36).cast(:uchar)
    stripes.bandjoin([stripes, stripes]).copy(interpretation: :srgb).bandjoin(255).write_to_file(SOURCE)
  end

  def test_the_source_is_drawn_at_the_scale_layout_chose
    image = Loomy.generate { layer SOURCE, width: 1091, height: 1246 }
    expected = Vips::Image.new_from_file(SOURCE).thumbnail_image(1091, height: 1246)
    rounded = Vips::Image.new_from_file(SOURCE).thumbnail_image(1090, height: 1246)

    assert_equal [1090, 1246], [image.width, image.height]
    refute_equal 0, (expected - rounded).abs.max, 'the source should tell the two scales apart'
    assert_equal 0, (image - expected).abs.max
  end

  # One declared axis leaves the other free, so the scale is the declared
  # axis' alone and the rounded size on the free axis plays no part.
  def test_a_single_declared_axis_keeps_its_scale
    image = Loomy.generate { layer SOURCE, height: 1246 }
    expected = Vips::Image.new_from_file(SOURCE).thumbnail_image(Loomy::Render::SourceLoader::NO_LIMIT, height: 1246)

    assert_equal [expected.width, expected.height], [image.width, image.height]
    assert_equal 0, (image - expected).abs.max
  end
end
