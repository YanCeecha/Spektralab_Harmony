#ifndef SPEKTRALAB_OHOS_JTHREAD_COMPAT_HPP
#define SPEKTRALAB_OHOS_JTHREAD_COMPAT_HPP

#include <thread>
#include <utility>

#if !defined(__cpp_lib_jthread)
namespace std {
class jthread {
public:
    jthread() noexcept = default;
    template <class Fn, class... Args>
    explicit jthread(Fn&& fn, Args&&... args)
        : t_(std::forward<Fn>(fn), std::forward<Args>(args)...) {}
    ~jthread() {
        if (t_.joinable()) {
            t_.join();
        }
    }
    jthread(const jthread&) = delete;
    jthread& operator=(const jthread&) = delete;
    jthread(jthread&& other) noexcept = default;
    jthread& operator=(jthread&& other) noexcept {
        if (this != &other) {
            if (t_.joinable()) {
                t_.join();
            }
            t_ = std::move(other.t_);
        }
        return *this;
    }
    bool joinable() const noexcept { return t_.joinable(); }
    void join() { t_.join(); }
    void detach() { t_.detach(); }

private:
    std::thread t_;
};
} // namespace std
#endif

#endif // SPEKTRALAB_OHOS_JTHREAD_COMPAT_HPP
