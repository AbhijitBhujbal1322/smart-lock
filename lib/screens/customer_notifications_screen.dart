
import 'package:flutter/material.dart';
import '../services/customer_repair_api.dart';

class CustomerNotificationsScreen extends StatefulWidget {
  final String customerUid;

  const CustomerNotificationsScreen({
    super.key,
    required this.customerUid,
  });

  @override
  State<CustomerNotificationsScreen> createState() =>
      _CustomerNotificationsScreenState();
}

class _CustomerNotificationsScreenState
    extends State<CustomerNotificationsScreen> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _notifications = [];

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    try {
      final result = await CustomerRepairApi.getNotifications(
        customerUid: widget.customerUid,
      );

      if (!mounted) return;

      setState(() {
        _notifications = result;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() => _isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load notifications: $e')),
      );
    }
  }


  Future<void> _markAsRead(
      Map<String, dynamic> notification,
      ) async {
    final rawId = notification['id'] ??
        notification['notification_id'];

    if (rawId == null) return;

    final int? id = int.tryParse(rawId.toString());

    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invalid notification ID'),
        ),
      );
      return;
    }

    try {
      // Call API and wait for server response.
      await CustomerRepairApi.markNotificationRead(
        notificationId: id,
        customerUid: widget.customerUid,
      );

      if (!mounted) return;
      setState(() {
        final index = _notifications.indexOf(notification);

        if (index != -1) {
          _notifications[index] = {
            ..._notifications[index],
            'is_read': true,
            'read': true,
          };
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Notification marked as read'),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to mark as read: $e'),
        ),
      );
    }
  }


  bool _isRead(Map<String, dynamic> item) {
    final value = item['is_read'] ?? item['read'] ?? false;
    return value == true || value == 1 || value == '1';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F5FA),
      appBar: AppBar(
        title: const Text('Notifications'),
        backgroundColor: const Color(0xFFF3F5FA),
        elevation: 0,
        actions: [
          IconButton(
            onPressed: _loadNotifications,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _notifications.isEmpty
          ? const Center(
        child: Text('No notifications available'),
      )
          : RefreshIndicator(
        onRefresh: _loadNotifications,
        child: ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: _notifications.length,
          separatorBuilder: (_, __) =>
          const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final item = _notifications[index];
            final isRead = _isRead(item);

            final title =
                item['title']?.toString() ?? 'Service Update';
            final message =
                item['message']?.toString() ??
                    item['body']?.toString() ??
                    '';
            final date =
                item['created_at']?.toString() ?? '';

            return Card(
              elevation: 0,
              color: Colors.white,
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: isRead
                      ? Colors.grey.shade200
                      : const Color(0xFFE8EBFF),
                  child: Icon(
                    Icons.notifications_active_outlined,
                    color: isRead
                        ? Colors.grey
                        : const Color(0xFF5B6CFF),
                  ),
                ),
                title: Text(
                  title,
                  style: TextStyle(
                    fontWeight: isRead
                        ? FontWeight.normal
                        : FontWeight.bold,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Column(
                    crossAxisAlignment:
                    CrossAxisAlignment.start,
                    children: [
                      Text(message),
                      if (date.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          date,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                      if (!isRead) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'UNREAD',
                          style: TextStyle(
                            color: Color(0xFF5B6CFF),
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                onTap: isRead
                    ? null
                    : () => _markAsRead(item),
              ),
            );
          },
        ),
      ),
    );
  }
}
