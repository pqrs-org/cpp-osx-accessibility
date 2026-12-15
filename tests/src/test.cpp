#include <boost/ut.hpp>
#include <chrono>
#include <cstdlib>
#include <future>
#include <memory>
#include <pqrs/osx/accessibility.hpp>
#include <pqrs/thread_wait.hpp>
#include <utility>
#include <vector>

class test_dispatcher_client final : public pqrs::dispatcher::dispatcher_client {
public:
  explicit test_dispatcher_client(std::weak_ptr<pqrs::dispatcher::dispatcher> dispatcher)
      : dispatcher_client(std::move(dispatcher)) {
  }
  using dispatcher_client::detach_from_dispatcher;

  ~test_dispatcher_client() override {
    detach_from_dispatcher();
  }
};

namespace {
pqrs_osx_accessibility_monitor_callback monitor_callback = nullptr;
}

// Simulate the Swift bridge so the C++ subscription test needs no Accessibility permission.
void pqrs_osx_accessibility_monitor_set_callback(pqrs_osx_accessibility_monitor_callback callback,
                                                 const pqrs_osx_accessibility_monitoring*,
                                                 uint64_t) {
  monitor_callback = callback;
}

void pqrs_osx_accessibility_monitor_unset_callback(uint64_t) {
  monitor_callback = nullptr;
}

void pqrs_osx_accessibility_monitor_trigger(uint64_t) {
  pqrs_osx_accessibility_snapshot snapshot{};
  snapshot.application_name = "TextEdit";
  snapshot.role = "AXTextArea";
  monitor_callback(1, &snapshot);
}

int main() {
  using namespace boost::ut;

  "monitor notification subscriptions"_test = [] {
    using monitor = pqrs::osx::accessibility::monitor;

    auto dispatcher = std::make_shared<pqrs::dispatcher::dispatcher>(
        std::make_shared<pqrs::dispatcher::hardware_time_source>());
    test_dispatcher_client barrier(dispatcher);

    auto trigger_and_wait = [&](monitor& instance) {
      instance.async_trigger();

      auto wait = pqrs::make_thread_wait();
      if (!barrier.enqueue_to_dispatcher([wait] {
            wait->notify();
          })) {
        std::abort();
      }
      wait->wait_notice();
    };

    monitor::initialize_shared_monitor(dispatcher);
    auto instance = monitor::get_shared_monitor().lock();
    expect(!instance->connect({}).connected());

    std::vector<std::string> notifications;
    bool delivered_on_dispatcher = true;
    auto connection = instance->connect({
        .frontmost_application_changed = [&](monitor::application_snapshot snapshot) {
          delivered_on_dispatcher &= dispatcher->dispatcher_thread();
          notifications.push_back(snapshot->get_name().value());
        },
        .focused_ui_element_changed = [&](monitor::focused_ui_element_snapshot snapshot) {
          delivered_on_dispatcher &= dispatcher->dispatcher_thread();
          notifications.push_back(snapshot->get_role().value());
        },
    });
    expect(connection.connected());
    trigger_and_wait(*instance);
    expect(delivered_on_dispatcher);
    expect(notifications == std::vector<std::string>{"TextEdit", "AXTextArea"});

    connection.reset();
    trigger_and_wait(*instance);
    expect(notifications.size() == 2_u);

    const monitor::handlers focus_handlers{
        .focused_ui_element_changed = [&](monitor::focused_ui_element_snapshot snapshot) {
          notifications.push_back(snapshot->get_role().value());
        },
    };
    auto focus_only = instance->connect(focus_handlers);
    expect(focus_only.connected());
    expect(static_cast<bool>(focus_handlers.focused_ui_element_changed));
    trigger_and_wait(*instance);
    expect(notifications == std::vector<std::string>{"TextEdit", "AXTextArea", "AXTextArea"});

    monitor::terminate_shared_monitor();
    expect(!focus_only.connected());
    expect(!instance->connect({.frontmost_application_changed = [](auto) {}}).connected());

    monitor::initialize_shared_monitor(dispatcher);
    auto replacement = monitor::get_shared_monitor().lock();
    unsigned replacement_notifications = 0;
    auto replacement_connection = replacement->connect({
        .frontmost_application_changed = [&](auto) {
          ++replacement_notifications;
        },
    });
    trigger_and_wait(*instance);
    expect(replacement_notifications == 0_u);
    trigger_and_wait(*replacement);
    expect(replacement_notifications == 1_u);
    expect(notifications.size() == 3_u);

    monitor::terminate_shared_monitor();
    barrier.detach_from_dispatcher();
    dispatcher->terminate();
  };

  "monitor destroys moved handler captures off the dispatcher"_test = [] {
    using monitor = pqrs::osx::accessibility::monitor;
    using namespace std::chrono_literals;

    auto dispatcher = std::make_shared<pqrs::dispatcher::dispatcher>(
        std::make_shared<pqrs::dispatcher::hardware_time_source>());
    auto barrier = std::make_shared<test_dispatcher_client>(dispatcher);

    monitor::initialize_shared_monitor(dispatcher);
    auto instance = monitor::get_shared_monitor().lock();
    for (bool active : {true, false}) {
      if (!active) {
        monitor::terminate_shared_monitor();
      }

      auto transferred = std::make_shared<std::promise<bool>>();
      auto destroyed = std::make_shared<std::promise<bool>>();
      auto transfer_result = transferred->get_future();
      auto destruction_result = destroyed->get_future();

      if (!barrier->enqueue_to_dispatcher([dispatcher, barrier, instance, active, transferred, destroyed] {
            auto capture = std::shared_ptr<void>(nullptr, [dispatcher, barrier, destroyed](void*) {
              // A destructor running on the dispatcher would stall this task.
              auto completion = std::make_shared<std::promise<void>>();
              auto crossed = completion->get_future();
              auto enqueued = barrier->enqueue_to_dispatcher([completion] {
                completion->set_value();
              });
              destroyed->set_value(enqueued && crossed.wait_for(2s) == std::future_status::ready &&
                                   !dispatcher->dispatcher_thread());
            });

            monitor::handlers callbacks{
                .frontmost_application_changed = [capture](auto) {},
                .focused_ui_element_changed = [capture = std::move(capture)](auto) {},
            };
            auto connection = instance->connect(std::move(callbacks));
            transferred->set_value(!callbacks.frontmost_application_changed &&
                                   !callbacks.focused_ui_element_changed &&
                                   connection.connected() == active);
            connection.reset();
          })) {
        std::abort();
      }

      expect(transfer_result.wait_for(5s) == std::future_status::ready && transfer_result.get());
      expect(destruction_result.wait_for(5s) == std::future_status::ready && destruction_result.get());
    }

    barrier->detach_from_dispatcher();
    dispatcher->terminate();
  };

  "monitor configuration equality"_test = [] {
    auto a = pqrs::osx::accessibility::monitor::configuration{};
    auto b = pqrs::osx::accessibility::monitor::configuration{};

    expect(a == b);

    b.focused_window = false;

    expect(a != b);
  };

  "application equality"_test = [] {
    pqrs::osx::accessibility::application a;
    a.set_name("TextEdit")
        .set_bundle_identifier("com.apple.TextEdit")
        .set_detection_source(pqrs::osx::accessibility::application::detection_source::workspace)
        .set_pid(123);

    pqrs::osx::accessibility::application b;
    b.set_name("TextEdit")
        .set_bundle_identifier("com.apple.TextEdit")
        .set_detection_source(pqrs::osx::accessibility::application::detection_source::workspace)
        .set_pid(123);

    expect(a == b);

    b.set_detection_source(pqrs::osx::accessibility::application::detection_source::ax_observer);

    expect(a != b);
  };

  "application accessors"_test = [] {
    pqrs::osx::accessibility::application a;

    expect(!a.get_name());
    expect(!a.get_bundle_identifier());
    expect(!a.get_bundle_path());
    expect(!a.get_file_path());
    expect(!a.get_pid());
    expect(a.get_detection_source() == pqrs::osx::accessibility::application::detection_source::none);

    a.set_name("TextEdit")
        .set_bundle_identifier("com.apple.TextEdit")
        .set_bundle_path("/System/Applications/TextEdit.app")
        .set_file_path("/System/Applications/TextEdit.app")
        .set_pid(123)
        .set_detection_source(pqrs::osx::accessibility::application::detection_source::workspace);

    expect(a.get_name() == "TextEdit");
    expect(a.get_bundle_identifier() == "com.apple.TextEdit");
    expect(a.get_bundle_path() == "/System/Applications/TextEdit.app");
    expect(a.get_file_path() == "/System/Applications/TextEdit.app");
    expect(a.get_pid() == 123);
    expect(a.get_detection_source() == pqrs::osx::accessibility::application::detection_source::workspace);
  };

  "focused_ui_element equality"_test = [] {
    pqrs::osx::accessibility::focused_ui_element a;
    a.set_role("AXTextArea")
        .set_subrole("AXSearchField")
        .set_identifier("spotlight-search")
        .set_window_title("Spotlight")
        .set_window_position_x(10.0)
        .set_window_position_y(20.0)
        .set_window_size_width(30.0)
        .set_window_size_height(40.0);

    pqrs::osx::accessibility::focused_ui_element b;
    b.set_role("AXTextArea")
        .set_subrole("AXSearchField")
        .set_identifier("spotlight-search")
        .set_window_title("Spotlight")
        .set_window_position_x(10.0)
        .set_window_position_y(20.0)
        .set_window_size_width(30.0)
        .set_window_size_height(40.0);

    expect(a == b);

    b.set_title("Search");

    expect(a != b);
  };

  "focused_ui_element accessors"_test = [] {
    pqrs::osx::accessibility::focused_ui_element e;

    expect(!e.get_role());
    expect(!e.get_subrole());
    expect(!e.get_role_description());
    expect(!e.get_title());
    expect(!e.get_description());
    expect(!e.get_identifier());
    expect(!e.get_window_title());
    expect(!e.get_window_position_x());
    expect(!e.get_window_position_y());
    expect(!e.get_window_size_width());
    expect(!e.get_window_size_height());

    e.set_role("AXTextArea")
        .set_subrole("AXSearchField")
        .set_role_description("text area")
        .set_title("Search")
        .set_description("Spotlight search")
        .set_identifier("spotlight-search")
        .set_window_title("Spotlight")
        .set_window_position_x(10.0)
        .set_window_position_y(20.0)
        .set_window_size_width(30.0)
        .set_window_size_height(40.0);

    expect(e.get_role() == "AXTextArea");
    expect(e.get_subrole() == "AXSearchField");
    expect(e.get_role_description() == "text area");
    expect(e.get_title() == "Search");
    expect(e.get_description() == "Spotlight search");
    expect(e.get_identifier() == "spotlight-search");
    expect(e.get_window_title() == "Spotlight");
    expect(e.get_window_position_x() == 10.0);
    expect(e.get_window_position_y() == 20.0);
    expect(e.get_window_size_width() == 30.0);
    expect(e.get_window_size_height() == 40.0);
  };

  return 0;
}
