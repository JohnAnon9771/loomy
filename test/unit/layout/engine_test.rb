# frozen_string_literal: true

require 'test_helper'

# Layout owns all of Loomy's geometry: percentages, fits, alignment, anchoring
# and stack offsets all resolve here, before anything is rendered.
class LayoutEngineTest < Minitest::Test
  SQUARE = 'test/assets/blue_square.png'  # 200x200
  TALL = 'test/assets/base_large.png'     # 4200x4800

  def test_declared_position_is_used_as_is
    frames, size = layout(size: [300, 300]) { layer SQUARE, x: 20, y: 30 }

    assert_equal [300, 300], size
    assert_frame({ x: 20, y: 30, width: 200, height: 200 }, frames.values.first)
  end

  def test_alignment_centres_using_the_rendered_size
    frames, = layout(size: [300, 100]) { layer SQUARE, width: 50, height: 50, align: :center }

    assert_equal 125, frames.values.first.x # (300 - 50) / 2
  end

  def test_anchor_resolves_both_axes
    frames, = layout(size: [200, 200]) { layer SQUARE, width: 50, height: 50, anchor: :bottom_right }

    frame = frames.values.first

    assert_equal [150, 150], [frame.x, frame.y]
  end

  def test_offsets_shift_an_aligned_node
    frames, = layout(size: [200, 200]) { layer SQUARE, width: 20, height: 20, align: :center, offset_x: 50 }

    assert_equal 140, frames.values.first.x # (200 - 20) / 2 + 50
  end

  def test_percentages_resolve_against_the_parent_box
    frames, = layout(size: [400, 200]) { layer SQUARE, width: '50%' }

    assert_equal 200, frames.values.first.width
  end

  def test_percentage_inside_a_sized_group_uses_the_group_box
    frames, = layout(size: [800, 800]) do
      group width: 200, height: 200 do
        layer SQUARE, width: '50%'
      end
    end

    layer_frame = frames.find { |node, _| node.is_a?(Loomy::AST::Layer) }.last

    assert_equal 100, layer_frame.width
  end

  def test_a_percentage_with_no_resolvable_parent_raises
    assert_raises(Loomy::LayoutError) do
      layout { layer SQUARE, width: '50%' }
    end
  end

  # The default fit preserves aspect ratio, so the rendered size is not
  # necessarily the requested box. Placement has to use the rendered size.
  def test_contain_fit_preserves_aspect_ratio
    frames, = layout(size: [500, 500]) { layer TALL, width: 200, height: 200 }

    frame = frames.values.first

    assert_equal [175, 200], [frame.width, frame.height] # 4200x4800 into 200x200
  end

  # Spelling out the default has to mean the same as leaving it off. It used to
  # take the "be exactly this box" branch, so the frame said 200x200 while the
  # image was 175x200 and anything aligned against it landed 12px off.
  def test_explicit_contain_matches_the_default
    default, = layout(size: [500, 500]) { layer TALL, width: 200, height: 200, align: :center }
    explicit, = layout(size: [500, 500]) { layer TALL, width: 200, height: 200, fit: :contain, align: :center }

    assert_equal frame_values(default), frame_values(explicit)
  end

  def test_cover_fit_fills_the_requested_box
    frames, = layout(size: [500, 500]) { layer TALL, width: 200, height: 200, fit: :cover }

    frame = frames.values.first

    assert_equal [200, 200], [frame.width, frame.height]
  end

  def test_fill_takes_the_parent_box_on_that_axis
    frames, = layout(size: [300, 100]) { layer solid: '#0f0', width: :fill, height: 50 }

    frame = frames.values.first

    assert_equal [300, 50], [frame.width, frame.height]
  end

  # :fill is relative to the parent exactly as a percentage is, and an auto-sized
  # canvas has no box to be relative to. A solid has no natural size either, so
  # it used to measure 1px and render a sliver; a file quietly came out at its
  # own size, which is not the size anyone asked for.
  def test_fill_with_no_resolvable_parent_raises
    assert_raises(Loomy::LayoutError) { layout { layer solid: '#f00', width: :fill, height: 50 } }
    assert_raises(Loomy::LayoutError) { layout { layer SQUARE, width: :fill } }
  end

  def test_fill_on_a_container_with_no_resolvable_parent_raises
    assert_raises(Loomy::LayoutError) { layout { group(width: :fill) { layer SQUARE } } }
  end

  # Only layers ever interpreted the sentinel. A container passed it straight
  # through as the box its children measured against, which blew up coercing a
  # Symbol to Integer.
  def test_fill_on_a_group_takes_the_parent_box
    frames, = layout(size: [300, 200]) do
      group width: :fill, height: :fill do
        layer SQUARE, width: 20, height: 20, align: :right
      end
    end

    group_frame = frames.find { |node, _| node.is_a?(Loomy::AST::Group) }.last

    assert_equal [300, 200], [group_frame.width, group_frame.height]
    assert_equal 280, layer_frames(frames).first.x
  end

  def test_fill_on_a_stack_takes_the_parent_box
    frames, = layout(size: [300, 200]) do
      vstack width: :fill do
        layer solid: '#f00', width: :fill, height: 20
      end
    end

    frame = layer_frames(frames).first

    assert_equal [300, 20], [frame.width, frame.height]
  end

  # A filled container has to hand its children a box they can measure against,
  # not the raw sentinel: this used to reach the percentage arithmetic as a
  # Symbol and raise NoMethodError.
  def test_percentage_inside_a_filled_group_uses_the_filled_box
    frames, = layout(size: [400, 200]) do
      group width: :fill do
        layer SQUARE, width: '50%'
      end
    end

    assert_equal 200, layer_frames(frames).first.width
  end

  def test_trimmed_layers_measure_at_their_opaque_extent
    frames, size = layout { layer 'test/assets/trim_test_source.png', trim: true }

    assert_equal [100, 100], size
    assert_equal [100, 100], [frames.values.first.width, frames.values.first.height]
  end

  def test_an_auto_sized_canvas_wraps_its_children
    _frames, size = layout do
      layer SQUARE, x: 10, y: 10
      layer SQUARE, x: 100, y: 100
    end

    assert_equal [300, 300], size
  end

  def test_vertical_stack_offsets_accumulate_with_spacing
    frames, = layout(size: [200, 300]) do
      vstack spacing: 20 do
        layer SQUARE, width: 100, height: 100
        layer SQUARE, width: 100, height: 80
      end
    end

    assert_equal [0, 120], layer_frames(frames).map(&:y)
  end

  def test_horizontal_stack_offsets_accumulate_along_x
    frames, = layout(size: [400, 200]) do
      hstack spacing: 25 do
        layer SQUARE, width: 40, height: 100
        layer SQUARE, width: 60, height: 100
      end
    end

    assert_equal [0, 65], layer_frames(frames).map(&:x)
  end

  def test_stack_cross_alignment_applies_to_children
    frames, = layout(size: [200, 200]) do
      vstack align: :center do
        layer SQUARE, width: 50, height: 50
      end
    end

    assert_equal 75, layer_frames(frames).first.x # (200 - 50) / 2
  end

  def test_a_child_overrides_the_stacks_cross_alignment
    frames, = layout(size: [200, 200]) do
      vstack align: :center do
        layer SQUARE, width: 50, height: 50, align: :right
      end
    end

    assert_equal 150, layer_frames(frames).first.x
  end

  def test_main_axis_distribution_centre
    frames, = layout(size: [200, 300]) do
      vstack distribute: :center do
        layer SQUARE, width: 50, height: 50
        layer SQUARE, width: 50, height: 50
      end
    end

    assert_equal [100, 150], layer_frames(frames).map(&:y) # 300 - 100 free, half above
  end

  def test_main_axis_distribution_space_between
    frames, = layout(size: [200, 300]) do
      vstack distribute: :space_between do
        layer SQUARE, width: 50, height: 50
        layer SQUARE, width: 50, height: 50
      end
    end

    assert_equal [0, 250], layer_frames(frames).map(&:y)
  end

  def test_main_axis_distribution_end
    frames, = layout(size: [200, 300]) do
      vstack spacing: 10, distribute: :end do
        layer SQUARE, width: 50, height: 50
        layer SQUARE, width: 50, height: 50
      end
    end

    assert_equal [190, 250], layer_frames(frames).map(&:y)
  end

  # ---- which sources are scaled down ----------------------------------------

  def test_a_source_drawn_smaller_on_either_axis_is_downscaled
    assert_equal([SQUARE].to_set, downscaled { layer SQUARE, width: 100 })
    assert_equal([SQUARE].to_set, downscaled { layer SQUARE, width: 300, height: 100, fit: :stretch })
  end

  def test_a_source_at_its_own_size_or_larger_is_not
    assert_empty(downscaled { layer SQUARE })
    assert_empty(downscaled { layer SQUARE, width: 300 })
  end

  # A crop or a trim is resampled from its region, so the region is what the
  # frame is compared against: 100px of it drawn at 100px is not scaled at all.
  def test_a_crop_is_compared_against_its_region
    assert_empty(downscaled { layer SQUARE, crop: [0, 0, 100, 100], width: 100 })
    assert_equal([SQUARE].to_set, downscaled { layer SQUARE, crop: [0, 0, 100, 100], width: 50 })
  end

  def test_a_trim_is_compared_against_its_content
    assert_empty(downscaled { layer 'test/assets/trim_test_source.png', trim: true })
  end

  private

  def downscaled(&)
    layout(size: [400, 400], &).last
  end

  def layout(**options, &)
    sources = Loomy::Render::SourceCache.new
    canvas = Loomy::DSL::PipelineBuilder.new(sources, options, &).build
    canvas = Loomy::AST::Pruner.new(canvas).call

    Loomy::Layout::Engine.new(sources).call(canvas)
  end

  def layer_frames(frames)
    frames.filter_map { |node, frame| frame if node.is_a?(Loomy::AST::Layer) }
  end

  def frame_values(frames)
    frames.values.map { |frame| [frame.x, frame.y, frame.width, frame.height] }
  end

  def assert_frame(expected, frame)
    assert_equal expected, { x: frame.x, y: frame.y, width: frame.width, height: frame.height }
  end
end
