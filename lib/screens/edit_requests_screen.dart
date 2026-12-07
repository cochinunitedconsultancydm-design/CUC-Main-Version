import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';
import '../services/edit_request_service.dart';
import '../theme.dart';

class EditRequestsScreen extends StatefulWidget {
  const EditRequestsScreen({super.key});

  @override
  State<EditRequestsScreen> createState() => _EditRequestsScreenState();
}

class _EditRequestsScreenState extends State<EditRequestsScreen> {
  final EditRequestService _service = EditRequestService();
  bool _isLoading = true;
  List<EditRequestItem> _allRequests = [];
  String _statusFilter = 'PENDING'; // 'PENDING', 'APPROVED', 'REJECTED', 'ALL'
  String _moduleFilter = 'All';
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _loadRequests(forceRefresh: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) _loadRequests(forceRefresh: true, silent: true);
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadRequests({bool forceRefresh = false, bool silent = false}) async {
    if (!silent && mounted) setState(() => _isLoading = true);
    final items = await _service.getAllRequests(forceRefresh: forceRefresh);
    if (mounted) {
      setState(() {
        _allRequests = items;
        _isLoading = false;
      });
    }
  }

  List<String> get _availableModules {
    final mods = _allRequests.map((e) => e.module).toSet().toList()..sort();
    return ['All', ...mods];
  }

  List<EditRequestItem> get _filteredRequests {
    return _allRequests.where((item) {
      if (_statusFilter != 'ALL' && item.status != _statusFilter) return false;
      if (_moduleFilter != 'All' && item.module != _moduleFilter) return false;
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final match = item.recordTitle.toLowerCase().contains(q) ||
            item.requestedByName.toLowerCase().contains(q) ||
            item.module.toLowerCase().contains(q) ||
            item.reasonCategory.toLowerCase().contains(q) ||
            item.reasonDetails.toLowerCase().contains(q);
        if (!match) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _showReviewModal(EditRequestItem item, {bool initialApprove = true}) async {
    final remarksCtrl = TextEditingController();
    bool isProcessing = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                const Icon(Icons.admin_panel_settings_rounded, color: Colors.purple),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Review ${item.module} Edit Request', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Text(
                        item.recordTitle,
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontWeight: FontWeight.normal),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.grey.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text('Requested By: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              Expanded(
                                child: Text(
                                  item.requestedByName,
                                  style: TextStyle(fontSize: 13, color: Colors.blue.shade800, fontWeight: FontWeight.bold),
                                ),
                              ),
                              Text(
                                _formatDate(item.requestedAt),
                                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Module: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              Text(item.module, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Reason: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              Expanded(child: Text(item.reasonCategory, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Text('Explanation:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          const SizedBox(height: 4),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: Text(
                              item.reasonDetails.isNotEmpty ? item.reasonDetails : 'No details provided',
                              style: const TextStyle(fontSize: 12, height: 1.4),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text('Admin Remarks (Mandatory for Rejection):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: remarksCtrl,
                      maxLines: 2,
                      decoration: InputDecoration(
                        hintText: 'Enter approval notes or rejection reason...',
                        hintStyle: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.all(10),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: isProcessing ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
              OutlinedButton.icon(
                onPressed: isProcessing
                    ? null
                    : () async {
                        final remarks = remarksCtrl.text.trim();
                        if (remarks.isEmpty) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('Please enter a rejection reason in Admin Remarks'), backgroundColor: Colors.red),
                          );
                          return;
                        }
                        setModalState(() => isProcessing = true);
                        final ok = await _service.reviewRequest(item, approve: false, remarks: remarks);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ok ? 'Edit request rejected.' : 'Failed to reject request.'),
                              backgroundColor: ok ? Colors.orange : Colors.red,
                            ),
                          );
                          _loadRequests(forceRefresh: true);
                        }
                      },
                icon: const Icon(Icons.cancel_outlined, size: 16, color: Colors.red),
                label: const Text('Reject', style: TextStyle(color: Colors.red)),
                style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.red)),
              ),
              ElevatedButton.icon(
                onPressed: isProcessing
                    ? null
                    : () async {
                        setModalState(() => isProcessing = true);
                        final ok = await _service.reviewRequest(
                          item,
                          approve: true,
                          remarks: remarksCtrl.text.trim(),
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(ok
                                  ? 'Edit request approved! ${item.requestedByName} can now edit this ${item.module}.'
                                  : 'Failed to approve request.'),
                              backgroundColor: ok ? Colors.green : Colors.red,
                            ),
                          );
                          _loadRequests(forceRefresh: true);
                        }
                      },
                icon: const Icon(Icons.check_circle_rounded, size: 16),
                label: const Text('Accept & Allow Edit'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade600,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _formatDate(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '-';
    return DateFormat('dd MMM yyyy, hh:mm a').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = _allRequests.where((r) => r.isPending).length;
    final approvedCount = _allRequests.where((r) => r.isApproved).length;
    final rejectedCount = _allRequests.where((r) => r.isRejected).length;
    final filtered = _filteredRequests;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Edit Requests',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Review, accept, or reject staff requests to edit existing records across all modules.',
                      style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: () => _loadRequests(forceRefresh: true),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Refresh'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryColor,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Summary Pills
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _statTab('PENDING', 'Pending ($pendingCount)', Colors.amber.shade800, Colors.amber.shade50),
              _statTab('APPROVED', 'Approved ($approvedCount)', Colors.green.shade700, Colors.green.shade50),
              _statTab('REJECTED', 'Rejected ($rejectedCount)', Colors.red.shade700, Colors.red.shade50),
              _statTab('ALL', 'All (${_allRequests.length})', Colors.blueGrey.shade700, Colors.blueGrey.shade50),
            ],
          ),
          const SizedBox(height: 16),

          // Search + Module Filter
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Search by staff name, record, module, or reason...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.grey.shade200)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.grey.shade200)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _availableModules.contains(_moduleFilter) ? _moduleFilter : 'All',
                    items: _availableModules
                        .map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 13))))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _moduleFilter = val);
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Request List
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.verified_outlined, size: 52, color: Colors.grey.shade300),
                            const SizedBox(height: 12),
                            Text(
                              _statusFilter == 'PENDING'
                                  ? 'No pending edit requests.'
                                  : 'No edit requests found for this filter.',
                              style: TextStyle(color: Colors.grey.shade500, fontSize: 14),
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final item = filtered[index];
                          return _buildRequestCard(item, index);
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _statTab(String key, String label, Color color, Color bgColor) {
    final isSelected = _statusFilter == key;
    return InkWell(
      onTap: () => setState(() => _statusFilter = key),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? color : bgColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isSelected ? color : color.withValues(alpha: 0.25)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: isSelected ? Colors.white : color,
          ),
        ),
      ),
    );
  }

  Widget _buildRequestCard(EditRequestItem item, int index) {
    final Color statusColor = item.isPending
        ? Colors.amber.shade800
        : (item.isApproved
            ? Colors.green.shade700
            : (item.status == 'COMPLETED' ? Colors.teal.shade700 : Colors.red.shade700));
    final Color statusBg = item.isPending
        ? Colors.amber.shade50
        : (item.isApproved
            ? Colors.green.shade50
            : (item.status == 'COMPLETED' ? Colors.teal.shade50 : Colors.red.shade50));

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: item.isPending ? Colors.amber.shade200 : Colors.grey.shade200),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  item.module.toUpperCase(),
                  style: const TextStyle(color: AppTheme.primaryColor, fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  item.status,
                  style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
              const Spacer(),
              Text(
                _formatDate(item.requestedAt),
                style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            item.recordTitle,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(Icons.person_outline_rounded, size: 15, color: Colors.blue.shade700),
              const SizedBox(width: 6),
              Text(
                'Requested by: ${item.requestedByName}',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.blue.shade800),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.reasonCategory,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                ),
                if (item.reasonDetails.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    item.reasonDetails,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.4),
                  ),
                ],
              ],
            ),
          ),
          if (!item.isPending && (item.reviewedBy != null || (item.reviewRemarks?.isNotEmpty ?? false))) ...[
            const SizedBox(height: 10),
            Text(
              'Reviewed by ${item.reviewedBy ?? "Admin"}${item.reviewRemarks?.isNotEmpty == true ? " • Remarks: ${item.reviewRemarks}" : ""}',
              style: TextStyle(fontSize: 12, color: statusColor, fontWeight: FontWeight.w500),
            ),
          ],
          if (item.isPending) ...[
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _showReviewModal(item, initialApprove: false),
                  icon: const Icon(Icons.cancel_outlined, size: 16),
                  label: const Text('Reject'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: BorderSide(color: Colors.red.shade300),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: () async {
                    final ok = await _service.reviewRequest(item, approve: true);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ok
                              ? 'Accepted! ${item.requestedByName} can now edit "${item.recordTitle}".'
                              : 'Failed to accept request.'),
                          backgroundColor: ok ? Colors.green : Colors.red,
                        ),
                      );
                      _loadRequests(forceRefresh: true);
                    }
                  },
                  icon: const Icon(Icons.check_circle_rounded, size: 16),
                  label: const Text('Accept Request'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade600,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    ).animate().fadeIn(delay: (30 * index).ms);
  }
}
