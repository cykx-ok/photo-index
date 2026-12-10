#pragma once

#include <atomic>
#include <thread>
#include <vector>

// 极简并行 for：把 [0,n) 分给 threads 个线程，谁空谁取下一个。
// 任务粒度是一张图，天然均衡；不做线程池是为了少一层状态，进程退出即结束。
template <typename Fn>
void pc_parallel_for(int n, int threads, Fn fn) {
  if (n <= 0) return;
  if (threads <= 1 || n == 1) {
    for (int i = 0; i < n; ++i) fn(i);
    return;
  }
  std::atomic<int> next{0};
  std::vector<std::thread> pool;
  pool.reserve(threads);
  for (int t = 0; t < threads; ++t) {
    pool.emplace_back([&] {
      for (;;) {
        const int i = next.fetch_add(1, std::memory_order_relaxed);
        if (i >= n) break;
        fn(i);
      }
    });
  }
  for (auto& th : pool) th.join();
}
