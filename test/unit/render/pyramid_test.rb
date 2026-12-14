# frozen_string_literal: true

require 'test_helper'

class PyramidUnitTest < Minitest::Test
  BASE = 'test/assets/base.png' # 500x500

  def test_a_tiff_pyramid_is_recognised_in_pages_and_in_subifds
    paged = tmp_path('pyramid_paged.tif')
    subifd = tmp_path('pyramid_subifd.tif')
    Vips::Image.new_from_file(BASE).tiffsave(paged, tile: true, pyramid: true)
    Vips::Image.new_from_file(BASE).tiffsave(subifd, tile: true, pyramid: true, subifd: true)

    assert levelled?(paged)
    assert levelled?(subifd)
  end

  def test_a_flat_tiff_or_a_png_is_not_a_pyramid
    flat = tmp_path('pyramid_flat.tif')
    Vips::Image.new_from_file(BASE).tiffsave(flat, tile: true)

    refute levelled?(flat)
    refute levelled?(BASE)
  end

  # Pages of one size pass the header test, and libvips' own check then turns
  # them down: the loader's shrink-on-load route has to come back with the
  # first page at the target, exactly as decoding it by hand would.
  def test_pages_that_are_not_levels_still_load_the_first_page
    path = tmp_path('pyramid_same_size_pages.tif')
    two = Vips::Image.new_from_file(BASE).join(Vips::Image.new_from_file('test/assets/overlay.png'), :vertical)
    two.copy.tap { |image| image.set_type(GObject::GINT_TYPE, 'page-height', 500) }.tiffsave(path)
    target = Loomy::Render::Target.new(width: 100, height: 100, fit: :contain)

    loaded = Loomy::Render::SourceLoader.new(Loomy::Render::SourceCache.new).load(path, target)
    by_hand = Vips::Image.new_from_file(path).thumbnail_image(100, height: 100)

    assert levelled?(path)
    assert_in_delta 0.0, (loaded.cast(:float) - by_hand.cast(:float)).abs.avg, 0.001
  end

  private

  def levelled?(path) = Loomy::Render::Pyramid.levelled?(Vips::Image.new_from_file(path))
end
