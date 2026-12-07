#import "AppDelegate.h"
#include <pqrs/osx/accessibility.hpp>
#include <pqrs/signal_slot/scoped_connection.hpp>

namespace {
NSTextField* makeLabel(NSRect frame, CGFloat fontSize, NSColor* color) {
  auto label = [[NSTextField alloc] initWithFrame:frame];
  label.bezeled = NO;
  label.drawsBackground = NO;
  label.editable = NO;
  label.selectable = YES;
  label.font = [NSFont systemFontOfSize:fontSize];
  label.textColor = color;
  label.lineBreakMode = NSLineBreakByTruncatingTail;
  return label;
}

NSString* makeUTF8String(const std::optional<std::string>& value, NSString* fallback = @"") {
  if (!value) {
    return fallback;
  }

  if (auto string = [NSString stringWithUTF8String:value->c_str()]) {
    return string;
  }

  return fallback;
}

NSString* makePointString(const std::optional<double>& x, const std::optional<double>& y) {
  if (!x || !y) {
    return nil;
  }

  return [NSString stringWithFormat:@"(%.1f, %.1f)", *x, *y];
}

NSString* makeSizeString(const std::optional<double>& width, const std::optional<double>& height) {
  if (!width || !height) {
    return nil;
  }

  return [NSString stringWithFormat:@"(%.1f x %.1f)", *width, *height];
}

NSString* makeDetectionSourceString(pqrs::osx::accessibility::application::detection_source value) {
  switch (value) {
    case pqrs::osx::accessibility::application::detection_source::workspace:
      return @"workspace";
    case pqrs::osx::accessibility::application::detection_source::ax_observer:
      return @"ax_observer";
    case pqrs::osx::accessibility::application::detection_source::none:
    default:
      return @"none";
  }
}
} // namespace

@interface AppDelegate ()

@property(strong) NSWindow* window;
@property(strong) NSTextField* permissionLabel;
@property(strong) NSTextField* applicationLabel;
@property(strong) NSTextField* roleLabel;
@property(strong) NSTextField* detailLabel;
@property(strong) NSButton* frontmostApplicationCheckbox;
@property(strong) NSButton* focusedUIElementCheckbox;
@property(strong) NSButton* focusedWindowCheckbox;

@end

@implementation AppDelegate {
  pqrs::signal_slot::scoped_connection _accessibilityConnection;
}

- (void)applicationDidFinishLaunching:(NSNotification*)notification {
  (void)notification;

  [self buildWindow];

  if (!pqrs::osx::accessibility::is_process_trusted()) {
    self.permissionLabel.stringValue = @"Accessibility permission is required. A system prompt will appear.";
    pqrs::osx::accessibility::is_process_trusted_with_prompt();
  } else {
    self.permissionLabel.stringValue = @"Accessibility permission is granted.";
  }

  pqrs::dispatcher::extra::initialize_shared_dispatcher();
  [self initializeAccessibilityMonitor];
}

- (void)initializeAccessibilityMonitor {
  pqrs::osx::accessibility::monitor::configuration configuration{
      .frontmost_application = self.frontmostApplicationCheckbox.state == NSControlStateValueOn,
      .focused_ui_element = self.focusedUIElementCheckbox.state == NSControlStateValueOn,
      .focused_window = self.focusedWindowCheckbox.state == NSControlStateValueOn,
  };

  pqrs::osx::accessibility::monitor::initialize_shared_monitor(
      pqrs::dispatcher::extra::get_shared_dispatcher(),
      configuration);

  if (auto monitor = pqrs::osx::accessibility::monitor::get_shared_monitor().lock()) {
    __weak AppDelegate* appDelegate = self;

    const auto onApplicationChanged = [appDelegate](const auto& application_ptr) {
      NSMutableArray<NSString*>* lines = [NSMutableArray array];

      NSString* name = makeUTF8String(application_ptr->get_name(), @"(unknown)");
      [lines addObject:[NSString stringWithFormat:@"Application: %@", name]];

      if (auto& bundleIdentifier = application_ptr->get_bundle_identifier()) {
        [lines addObject:[NSString stringWithFormat:@"Bundle ID: %@", makeUTF8String(bundleIdentifier)]];
      }
      if (auto& bundlePath = application_ptr->get_bundle_path()) {
        [lines addObject:[NSString stringWithFormat:@"Bundle path: %@", makeUTF8String(bundlePath)]];
      }
      if (auto& filePath = application_ptr->get_file_path()) {
        [lines addObject:[NSString stringWithFormat:@"File path: %@", makeUTF8String(filePath)]];
      }
      if (auto& pid = application_ptr->get_pid()) {
        [lines addObject:[NSString stringWithFormat:@"PID: %d", *pid]];
      }
      [lines addObject:[NSString stringWithFormat:@"Detection source: %@",
                                                  makeDetectionSourceString(
                                                      application_ptr->get_detection_source())]];

      NSString* text = [lines componentsJoinedByString:@"\n"];

      dispatch_async(dispatch_get_main_queue(), ^{
        appDelegate.applicationLabel.stringValue = text;
      });
    };

    const auto onFocusedUIElementChanged = [appDelegate](const auto& focused_ui_element_ptr) {
      NSString* roleText = nil;
      NSString* detailText = @"";

      NSString* role = makeUTF8String(focused_ui_element_ptr->get_role(), @"(unknown)");
      NSString* subrole = makeUTF8String(focused_ui_element_ptr->get_subrole());
      roleText = subrole.length > 0
                     ? [NSString stringWithFormat:@"Focused element: %@ / %@", role, subrole]
                     : [NSString stringWithFormat:@"Focused element: %@", role];

      NSMutableArray<NSString*>* lines = [NSMutableArray array];
      if (auto& roleDescription = focused_ui_element_ptr->get_role_description()) {
        [lines addObject:[NSString stringWithFormat:@"Role description: %@", makeUTF8String(roleDescription)]];
      }
      if (auto& title = focused_ui_element_ptr->get_title()) {
        [lines addObject:[NSString stringWithFormat:@"Title: %@", makeUTF8String(title)]];
      }
      if (auto& description = focused_ui_element_ptr->get_description()) {
        [lines addObject:[NSString stringWithFormat:@"Description: %@", makeUTF8String(description)]];
      }
      if (auto& identifier = focused_ui_element_ptr->get_identifier()) {
        [lines addObject:[NSString stringWithFormat:@"Identifier: %@", makeUTF8String(identifier)]];
      }
      if (auto& windowTitle = focused_ui_element_ptr->get_window_title()) {
        [lines addObject:[NSString stringWithFormat:@"Focused window title: %@", makeUTF8String(windowTitle)]];
      }
      if (auto string = makePointString(focused_ui_element_ptr->get_window_position_x(),
                                        focused_ui_element_ptr->get_window_position_y())) {
        [lines addObject:[NSString stringWithFormat:@"Focused window position: %@", string]];
      }
      if (auto string = makeSizeString(focused_ui_element_ptr->get_window_size_width(),
                                       focused_ui_element_ptr->get_window_size_height())) {
        [lines addObject:[NSString stringWithFormat:@"Focused window size: %@", string]];
      }

      detailText = [lines componentsJoinedByString:@"\n"];

      dispatch_async(dispatch_get_main_queue(), ^{
        appDelegate.roleLabel.stringValue = roleText;
        appDelegate.detailLabel.stringValue = detailText;
      });
    };

    _accessibilityConnection = monitor->connect({
        .frontmost_application_changed = onApplicationChanged,
        .focused_ui_element_changed = onFocusedUIElementChanged,
    });
    monitor->async_trigger();
  }
}

- (void)monitoringOptionChanged:(id)sender {
  (void)sender;

  if (auto monitor = pqrs::osx::accessibility::monitor::get_shared_monitor().lock()) {
    monitor->set_configuration({
        .frontmost_application = self.frontmostApplicationCheckbox.state == NSControlStateValueOn,
        .focused_ui_element = self.focusedUIElementCheckbox.state == NSControlStateValueOn,
        .focused_window = self.focusedWindowCheckbox.state == NSControlStateValueOn,
    });
  }
}

- (void)applicationWillTerminate:(NSNotification*)notification {
  (void)notification;

  _accessibilityConnection.reset();
  pqrs::osx::accessibility::monitor::terminate_shared_monitor();
  pqrs::dispatcher::extra::terminate_shared_dispatcher();
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {
  (void)sender;
  return YES;
}

- (void)buildWindow {
  self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 680, 440)
                                            styleMask:(NSWindowStyleMaskTitled |
                                                       NSWindowStyleMaskClosable |
                                                       NSWindowStyleMaskMiniaturizable |
                                                       NSWindowStyleMaskResizable)
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
  self.window.title = @"Accessibility Monitor Example";
  self.window.level = NSFloatingWindowLevel;
  self.window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces;

  NSScreen* screen = NSApp.mainWindow.screen ?: NSScreen.mainScreen ?
                                                                    : NSScreen.screens.firstObject;
  if (screen) {
    NSRect visibleFrame = screen.visibleFrame;
    NSRect windowFrame = self.window.frame;
    NSPoint topLeftPoint = NSMakePoint(NSMaxX(visibleFrame) - NSWidth(windowFrame), NSMaxY(visibleFrame));
    [self.window setFrameTopLeftPoint:topLeftPoint];
  }

  auto contentView = self.window.contentView;

  auto headingLabel = makeLabel(NSMakeRect(20, 390, 640, 24), 20, NSColor.labelColor);
  headingLabel.stringValue = @"Frontmost application and focused element";
  [contentView addSubview:headingLabel];

  self.permissionLabel = makeLabel(NSMakeRect(20, 356, 640, 20), 12, NSColor.secondaryLabelColor);
  [contentView addSubview:self.permissionLabel];

  self.frontmostApplicationCheckbox = [NSButton checkboxWithTitle:@"Supplement frontmost application detection with Accessibility"
                                                           target:self
                                                           action:@selector(monitoringOptionChanged:)];
  self.frontmostApplicationCheckbox.frame = NSMakeRect(20, 324, 640, 20);
  self.frontmostApplicationCheckbox.state = NSControlStateValueOn;
  [contentView addSubview:self.frontmostApplicationCheckbox];

  self.focusedUIElementCheckbox = [NSButton checkboxWithTitle:@"Monitor focused UI element"
                                                       target:self
                                                       action:@selector(monitoringOptionChanged:)];
  self.focusedUIElementCheckbox.frame = NSMakeRect(20, 298, 640, 20);
  self.focusedUIElementCheckbox.state = NSControlStateValueOn;
  [contentView addSubview:self.focusedUIElementCheckbox];

  self.focusedWindowCheckbox = [NSButton checkboxWithTitle:@"Monitor focused window"
                                                    target:self
                                                    action:@selector(monitoringOptionChanged:)];
  self.focusedWindowCheckbox.frame = NSMakeRect(20, 272, 640, 20);
  self.focusedWindowCheckbox.state = NSControlStateValueOn;
  [contentView addSubview:self.focusedWindowCheckbox];

  self.applicationLabel = makeLabel(NSMakeRect(20, 164, 640, 96), 13, NSColor.labelColor);
  self.applicationLabel.usesSingleLineMode = NO;
  [contentView addSubview:self.applicationLabel];

  self.roleLabel = makeLabel(NSMakeRect(20, 136, 640, 20), 13, NSColor.labelColor);
  [contentView addSubview:self.roleLabel];

  self.detailLabel = makeLabel(NSMakeRect(20, 12, 640, 112), 13, NSColor.secondaryLabelColor);
  self.detailLabel.usesSingleLineMode = NO;
  [contentView addSubview:self.detailLabel];

  [self.window makeKeyAndOrderFront:nil];
}

@end
