import 'dart:collection';

/// Something that happened before an error: a screen, a tap, an HTTP call.
class Breadcrumb {
  Breadcrumb({
    required this.message,
    this.category = 'app',
    this.level = 'info',
    this.data,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now().toUtc();

  final String message;

  /// e.g. `navigation`, `ui`, `http`, `app`.
  final String category;
  final String level;
  final Map<String, Object?>? data;
  final DateTime timestamp;

  Map<String, Object?> toJson() => {
        'at': timestamp.toUtc().toIso8601String(),
        'category': category,
        'message': message.length <= 200 ? message : message.substring(0, 200),
        if (level != 'info') 'level': level,
        if (data != null && data!.isNotEmpty) 'data': data,
      };
}

/// The last [capacity] breadcrumbs, oldest first.
class BreadcrumbBuffer {
  BreadcrumbBuffer(this.capacity);

  final int capacity;
  final ListQueue<Breadcrumb> _items = ListQueue<Breadcrumb>();

  void add(Breadcrumb crumb) {
    if (capacity <= 0) return;
    _items.addLast(crumb);
    while (_items.length > capacity) {
      _items.removeFirst();
    }
  }

  List<Breadcrumb> snapshot() => List.unmodifiable(_items);

  int get length => _items.length;

  void clear() => _items.clear();
}
