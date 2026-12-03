#include <node_api.h>

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

namespace {

constexpr const char* kGlassViewIdentifier = "LumiereLiquidGlassView";

double readNumberProperty(napi_env env, napi_value obj, const char* key, double fallback) {
  bool hasProp = false;
  if (napi_has_named_property(env, obj, key, &hasProp) != napi_ok || !hasProp) {
    return fallback;
  }
  napi_value val = nullptr;
  if (napi_get_named_property(env, obj, key, &val) != napi_ok) {
    return fallback;
  }
  napi_valuetype type = napi_undefined;
  if (napi_typeof(env, val, &type) != napi_ok || type != napi_number) {
    return fallback;
  }
  double result = fallback;
  if (napi_get_value_double(env, val, &result) != napi_ok) {
    return fallback;
  }
  return result;
}

napi_value makeString(napi_env env, const char* text) {
  napi_value result = nullptr;
  napi_create_string_utf8(env, text, NAPI_AUTO_LENGTH, &result);
  return result;
}

napi_value applyLiquidGlass(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = {nullptr, nullptr};
  if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
    return makeString(env, "fallback");
  }

  bool isBuffer = false;
  if (napi_is_buffer(env, argv[0], &isBuffer) != napi_ok || !isBuffer) {
    return makeString(env, "fallback");
  }

  void* data = nullptr;
  size_t length = 0;
  if (napi_get_buffer_info(env, argv[0], &data, &length) != napi_ok || data == nullptr ||
      length < sizeof(void*)) {
    return makeString(env, "fallback");
  }

  double cornerRadius = 14.0;
  double tintRed = 31.0 / 255.0;
  double tintGreen = 29.0 / 255.0;
  double tintBlue = 27.0 / 255.0;
  double tintAlpha = 0.36;

  if (argc >= 2 && argv[1] != nullptr) {
    napi_valuetype optType = napi_undefined;
    if (napi_typeof(env, argv[1], &optType) == napi_ok && optType == napi_object) {
      cornerRadius = readNumberProperty(env, argv[1], "cornerRadius", cornerRadius);
      tintRed = readNumberProperty(env, argv[1], "tintRed", tintRed);
      tintGreen = readNumberProperty(env, argv[1], "tintGreen", tintGreen);
      tintBlue = readNumberProperty(env, argv[1], "tintBlue", tintBlue);
      tintAlpha = readNumberProperty(env, argv[1], "tintAlpha", tintAlpha);
    }
  }

  if (@available(macOS 26.0, *)) {
    @autoreleasepool {
      if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency) {
        return makeString(env, "fallback");
      }

      NSView* contentView = *reinterpret_cast<NSView* const*>(data);
      if (contentView == nil || ![contentView isKindOfClass:[NSView class]]) {
        return makeString(env, "fallback");
      }

      NSWindow* window = contentView.window;
      NSView* hostView = contentView.superview != nil ? contentView.superview : contentView;
      if (window == nil || hostView == nil) {
        return makeString(env, "fallback");
      }

      window.opaque = NO;
      window.backgroundColor = NSColor.clearColor;
      window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

      NSString* identifier = [NSString stringWithUTF8String:kGlassViewIdentifier];
      for (NSView* existing in [hostView.subviews copy]) {
        if ([existing.identifier isEqualToString:identifier]) {
          [existing removeFromSuperview];
        }
      }

      NSGlassEffectView* glassView = [[NSGlassEffectView alloc] initWithFrame:hostView.bounds];
      glassView.identifier = identifier;
      glassView.style = NSGlassEffectViewStyleRegular;
      glassView.cornerRadius = static_cast<CGFloat>(cornerRadius);
      glassView.tintColor = [NSColor colorWithSRGBRed:static_cast<CGFloat>(tintRed)
                                                green:static_cast<CGFloat>(tintGreen)
                                                 blue:static_cast<CGFloat>(tintBlue)
                                                alpha:static_cast<CGFloat>(tintAlpha)];
#if defined(__MAC_OS_X_VERSION_MAX_ALLOWED) && __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
      if (@available(macOS 27.0, *)) {
        glassView.effectIsInteractive = YES;
      }
#endif
      glassView.translatesAutoresizingMaskIntoConstraints = NO;

      if (hostView == contentView) {
        [hostView addSubview:glassView positioned:NSWindowBelow relativeTo:nil];
      } else {
        [hostView addSubview:glassView positioned:NSWindowBelow relativeTo:contentView];
      }

      [NSLayoutConstraint activateConstraints:@[
        [glassView.leadingAnchor constraintEqualToAnchor:hostView.leadingAnchor],
        [glassView.trailingAnchor constraintEqualToAnchor:hostView.trailingAnchor],
        [glassView.topAnchor constraintEqualToAnchor:hostView.topAnchor],
        [glassView.bottomAnchor constraintEqualToAnchor:hostView.bottomAnchor],
      ]];

      return makeString(env, "liquid-glass");
    }
  }

  return makeString(env, "fallback");
}

napi_value initModule(napi_env env, napi_value exports) {
  napi_value fn = nullptr;
  if (napi_create_function(env, "applyLiquidGlass", NAPI_AUTO_LENGTH, applyLiquidGlass, nullptr,
                           &fn) == napi_ok) {
    napi_set_named_property(env, exports, "applyLiquidGlass", fn);
  }
  return exports;
}

}  // namespace

NAPI_MODULE(NODE_GYP_MODULE_NAME, initModule)
