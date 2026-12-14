# frozen_string_literal: true

require 'benchmark/ips'
require 'fileutils'
require 'shellwords'
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
require 'loomy'

# Benchmark assets live under bench/tmp (gitignored) with names of their own.
# They used to be written into test/assets under the same filenames the test
# suite used, so whichever ran first decided what "base_large.png" meant.
TMP = File.expand_path('bench/tmp', __dir__)
FileUtils.mkdir_p(TMP)

def asset(name)
  File.join(TMP, name)
end

def build_asset(name)
  path = asset(name)
  return path if File.exist?(path)

  puts "Generating #{name}..."
  yield.cast(:uchar).write_to_file(path)
  path
end

BASE = build_asset('base_1024.png') do
  Vips::Image.black(1024, 1024, bands: 3).linear([1], [128, 128, 128]).bandjoin(255)
end

OVERLAY = build_asset('overlay_500.png') do
  Vips::Image.black(500, 500, bands: 3).linear([1], [255, 0, 0]).bandjoin(255)
end

BASE_LARGE = build_asset('base_4200x4800.png') do
  Vips::Image.black(4200, 4800, bands: 3).linear([1], [50, 50, 50]).bandjoin(255)
end

OVERLAY_LARGE = build_asset('overlay_2000.png') do
  Vips::Image.black(2000, 2000, bands: 3).linear([1], [0, 255, 0]).bandjoin(255)
end

TRIM_SOURCE = build_asset('trim_2000_with_500_content.png') do
  content = Vips::Image.black(500, 500, bands: 3).linear([1], [0, 0, 255]).bandjoin(255)
  content.embed(750, 750, 2000, 2000, extend: :background, background: [0, 0, 0, 0])
end

# A transparent print art at the size one arrives in, with noise in its colour
# so that it compresses like a real one: ~48 MB, ~175 ms to decode. The flat
# assets above decode in a few ms, which hides exactly the cost a large art
# brings -- PNG inflate, on one thread.
ART = build_asset('art_noisy_4200x4800.png') do
  rgb = [128, 100, 160].map { |mean| Vips::Image.gaussnoise(4200, 4800, sigma: 5, mean: mean) }
  alpha = Vips::Image.black(4200, 4800).draw_circle(255, 2100, 2400, 1900, fill: true)

  rgb.first.bandjoin(rgb.drop(1) + [alpha]).copy(interpretation: :srgb)
end

# The shape of a product mockup: the art scaled down onto an opaque base and
# written as a JPEG.
def mockup(format = '.jpg')
  Loomy.to_blob(format, size: [2000, 2000], quality: 85) do
    layer solid: '#d8d4cc'
    layer ART, width: 800, x: 600, y: 500, blend: :multiply
  end
end

# libvips is demand-driven: Loomy.generate only assembles the pipeline, it does
# not compute pixels. Materialising to memory measures the composition engine
# without folding PNG encode time into the number.
def materialize(image)
  image.write_to_memory
end

def rss_mb = `ps -o rss= -p #{Process.pid}`.to_i / 1024.0

# Streaming a source instead of decoding it whole is a memory win, and the
# throughput numbers below cannot see it. That is exactly why it went
# unmeasured: this file only ever reported img/s.
#
# The first two render the same thing by the two public routes. `render`
# writes the image once and drops it, so sources the tree reads once are
# streamed; `generate` hands the image back for the caller to read whenever it
# likes, so nothing is. The third is the art the render scales down, which is
# decoded whole even by `to_blob`, because streaming it is slower.
RSS_SCENARIOS = {
  'streamed' => lambda {
    Loomy.render(asset('out_rss.png'), size: [4200, 4800]) do
      layer BASE_LARGE
      layer OVERLAY_LARGE, x: 500, y: 500
    end
  },
  'whole' => lambda {
    image = Loomy.generate(size: [4200, 4800]) do
      layer BASE_LARGE
      layer OVERLAY_LARGE, x: 500, y: 500
    end
    image.write_to_file(asset('out_rss.png'))
  },
  # The libvips cache is off, as in its own section below.
  'art downscaled' => lambda {
    Vips.cache_set_max(0)
    mockup
  }
}.freeze

# Each scenario is measured in its own process. RSS is a high-water mark that
# never comes back down, so one measured after another has already peaked
# reports no growth at all.
if ARGV.first == '--rss'
  before = rss_mb
  peak = before
  5.times do
    RSS_SCENARIOS.fetch(ARGV[1]).call
    peak = [peak, rss_mb].max
  end
  print format('%.0f', peak - before)
  exit
end

puts
puts "ruby #{RUBY_VERSION} / libvips #{Vips.version(0)}.#{Vips.version(1)}.#{Vips.version(2)}"
puts

puts '== Composition only (generate + materialize, no encoding) =='
Benchmark.ips do |x|
  x.config(time: 5, warmup: 2)

  x.report('simple: 2 layers') do
    materialize(Loomy.generate(size: [1024, 1024]) do
      layer BASE
      layer OVERLAY, x: 200, y: 200
    end)
  end

  x.report('complex: 5 layers, no effects') do
    materialize(Loomy.generate(size: [1024, 1024]) do
      layer BASE
      layer OVERLAY, x: 50, y: 50, blend: :multiply
      layer OVERLAY, x: 400, y: 400, width: 200, height: 200, fit: :cover
      layer OVERLAY, x: 600, y: 100
      layer OVERLAY, x: 100, y: 600
    end)
  end

  # The old bench passed `blur: 5` / `grayscale: true` as keyword arguments.
  # Those are not effects — they landed in the property hash and were ignored,
  # so the "with effects" number was measured with zero effects applied.
  # Effects come from the block DSL.
  x.report('complex: 5 layers, with effects') do
    materialize(Loomy.generate(size: [1024, 1024]) do
      layer BASE
      layer OVERLAY, x: 50, y: 50, blend: :multiply
      layer OVERLAY, x: 400, y: 400, width: 200, height: 200, fit: :cover
      layer OVERLAY, x: 600, y: 100 do
        blur radius: 5
      end
      layer OVERLAY, x: 100, y: 600 do
        grayscale
      end
    end)
  end

  x.report('group: shrink-on-load inside a group') do
    materialize(Loomy.generate(size: [1000, 1000]) do
      layer OVERLAY
      group x: 100, y: 100, width: 400, height: 400 do
        layer BASE_LARGE, width: 200, height: 200
      end
    end)
  end

  x.compare!
end

puts
puts '== End to end (render to PNG on disk, includes encoding) =='
Benchmark.ips do |x|
  x.config(time: 5, warmup: 2)

  x.report('simple: 2 layers -> png') do
    Loomy.render(asset('out_simple.png'), size: [1024, 1024]) do
      layer BASE
      layer OVERLAY, x: 200, y: 200
    end
  end

  x.report('4k: 3 layers -> png') do
    Loomy.render(asset('out_large.png'), size: [4200, 4800]) do
      layer BASE_LARGE
      layer OVERLAY_LARGE, x: 500, y: 500
      layer OVERLAY, x: 100, y: 100
    end
  end

  x.report('trim: 2000px source, 500px content -> png') do
    Loomy.render(asset('out_trim.png'), size: [4200, 4800]) do
      layer BASE_LARGE
      layer TRIM_SOURCE, trim: true, x: 1000, y: 1000
    end
  end

  x.compare!
end

puts
puts '== Large art (libvips operation cache off) =='

# libvips caches up to 100 MB of decoded operations, so rendering the same PNG
# over and over in one process skips its decode from the second time on -- and
# a source decoded whole is exactly what that cache keeps. A request for an art
# the process has not seen has no such luck, so this is measured without it,
# and last, so it leaves the sections above as they were.
Vips.cache_set_max(0)
Benchmark.ips do |x|
  x.config(time: 5, warmup: 2)

  x.report('4200x4800 noisy PNG -> 800px -> jpg') { mockup }
end

puts
puts '== Peak memory (5 renders per process) =='

RSS_SCENARIOS.each_key do |scenario|
  growth = `#{RbConfig.ruby} #{__FILE__} --rss #{scenario.shellescape}`

  puts format('  %<scenario>-24s RSS +%<growth>s MB', scenario: scenario, growth: growth)
end
