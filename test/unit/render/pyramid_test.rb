# frozen_string_literal: true

require 'test_helper'

class PyramidUnitTest < Minitest::Test
  BASE = 'test/assets/base.png' # 500x500

  def test_a_tiff_pyramid_is_recognised_in_pages_and_in_subifds
    paged = tmp_path('pyramid_paged.tif')
    subifd = tmp_path('pyramid_subifd.tif')
    Vips::Image.new_from_file(BASE).tiffsave(paged, tile: true, pyramid: true)
    Vips::Image.new_from_file(BASE).tiffsave(subifd, tile: true, pyramid: true, subifd: true)

    assert Loomy::Render::Pyramid.levelled?(paged)
    assert Loomy::Render::Pyramid.levelled?(subifd)
  end

  def test_a_flat_tiff_or_a_png_is_not_a_pyramid
    flat = tmp_path('pyramid_flat.tif')
    Vips::Image.new_from_file(BASE).tiffsave(flat, tile: true)

    refute Loomy::Render::Pyramid.levelled?(flat)
    refute Loomy::Render::Pyramid.levelled?(BASE)
  end

  # Several pages, none of them a level: libvips would decode the first in full,
  # so there is nothing for shrink-on-load to gain.
  def test_pages_of_one_size_are_not_a_pyramid
    path = tmp_path('pyramid_same_size_pages.tif')
    two = Vips::Image.new_from_file(BASE).join(Vips::Image.new_from_file(BASE), :vertical)
    two.copy.tap { |image| image.set_type(GObject::GINT_TYPE, 'page-height', 500) }.tiffsave(path)

    refute Loomy::Render::Pyramid.levelled?(path)
  end

  # The loader then decodes it in full, which is where a broken file is reported.
  def test_a_file_that_will_not_open_is_not_a_pyramid
    refute Loomy::Render::Pyramid.levelled?('test/assets/nope.tif')
  end
end
