#include "cpu.h"
#include "net.h"

#include <new>

#define EXPORT extern "C" __attribute__((visibility("default")))

// Loads a model from memory. [weights] must outlive it, aligned to 4 bytes.
// Null when the model cannot be read.
EXPORT ncnn::Net *text_finder_load(const char *param,
                                   const unsigned char *weights, int threads) {
  ncnn::Net *net = new (std::nothrow) ncnn::Net;
  if (!net) return nullptr;
  net->opt.num_threads = threads;
  if (net->load_param_mem(param) != 0 || net->load_model(weights) <= 0) {
    delete net;
    return nullptr;
  }
  return net;
}

EXPORT void text_finder_free(ncnn::Net *net) { delete net; }

// Writes how likely each pixel of [rgb] is to be text to [out], from 0 to 1.
// [width] and [height] are multiples of 32. Returns 0 on success.
EXPORT int text_finder_run(const ncnn::Net *net, const unsigned char *rgb,
                           int width, int height, float *out) {
  ncnn::Mat in =
      ncnn::Mat::from_pixels(rgb, ncnn::Mat::PIXEL_RGB2BGR, width, height);
  if (in.empty()) return -1;
  const float mean[] = {0.485f * 255, 0.456f * 255, 0.406f * 255};
  const float scale[] = {1 / 0.229f / 255, 1 / 0.224f / 255, 1 / 0.225f / 255};
  in.substract_mean_normalize(mean, scale);
  ncnn::Extractor extractor = net->create_extractor();
  ncnn::Mat map;
  if (extractor.input("in0", in) != 0) return -1;
  if (extractor.extract("out0", map) != 0) return -1;
  if (map.w != width || map.h != height) return -1;
  for (int y = 0; y < height; y++) {
    memcpy(out + y * width, map.row(y), width * sizeof(float));
  }
  return 0;
}
