import 'package:flutter/material.dart';
import '../services/edit_request_service.dart';

/// Shows the unified Request Edit Permission dialog for any non-admin staff member.
/// Returns `true` if a new request was submitted.
Future<bool> showRequestEditPermissionDialog(
  BuildContext context, {
  required String module,
  required String recordId,
  required String recordTitle,
  EditRequestItem? existingRequest,
}) async {
  String selectedCategory = EditRequestService.defaultReasonCategories.first;
  final detailsController = TextEditingController();
  bool isSubmitting = false;

  final bool hasPending = existingRequest != null && existingRequest.isPending;
  final bool wasRejected = existingRequest != null && existingRequest.isRejected;

  final submitted = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(Icons.edit_calendar_rounded, color: Colors.blue.shade700),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Request Edit Permission',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    Text(
                      '$module • $recordTitle',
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
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasPending)
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.hourglass_top_rounded, color: Colors.amber.shade900, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Your request is pending Admin approval.\nReason: ${existingRequest.reasonCategory}',
                              style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (wasRejected)
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.red.shade200),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.cancel_outlined, color: Colors.red.shade900, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Previous request was rejected: ${existingRequest.reviewRemarks?.isNotEmpty == true ? existingRequest.reviewRemarks : "No remarks provided"}\nYou may submit a new request below.',
                              style: TextStyle(fontSize: 12, color: Colors.red.shade900),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Text('Defined Reason *', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: selectedCategory,
                    isExpanded: true,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                    items: EditRequestService.defaultReasonCategories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 13))))
                        .toList(),
                    onChanged: hasPending
                        ? null
                        : (val) {
                            if (val != null) setModalState(() => selectedCategory = val);
                          },
                  ),
                  const SizedBox(height: 16),
                  const Text('Detailed Explanation *', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: detailsController,
                    enabled: !hasPending,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: 'Explain what needs to be changed and why (minimum 5 characters)...',
                      hintStyle: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.all(12),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Only Admin can approve edit requests. Once accepted, you will be able to edit this record.',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Close')),
            if (!hasPending)
              ElevatedButton.icon(
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final details = detailsController.text.trim();
                        if (details.length < 5) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text('Please enter a detailed explanation (minimum 5 characters)'),
                              backgroundColor: Colors.red,
                            ),
                          );
                          return;
                        }
                        setModalState(() => isSubmitting = true);
                        final created = await EditRequestService().submitRequest(
                          module: module,
                          recordId: recordId,
                          recordTitle: recordTitle,
                          reasonCategory: selectedCategory,
                          reasonDetails: details,
                        );
                        if (ctx.mounted) {
                          if (created != null) {
                            Navigator.pop(ctx, true);
                          } else {
                            setModalState(() => isSubmitting = false);
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text('Failed to submit edit request. Please try again.'),
                                backgroundColor: Colors.red,
                              ),
                            );
                          }
                        }
                      },
                icon: const Icon(Icons.send_rounded, size: 16),
                label: isSubmitting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Submit Request'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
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

  if (submitted == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Edit request sent to Admin for approval'),
        backgroundColor: Colors.green,
      ),
    );
  }
  return submitted == true;
}

/// Checks if a non-admin staff member is allowed to edit [module]/[recordId].
/// If [_isAdmin] is true or an approved request exists for the current user,
/// returns `true`. Otherwise opens [showRequestEditPermissionDialog] and returns `false`.
Future<bool> ensureEditPermissionOrRequest(
  BuildContext context, {
  required bool isAdmin,
  required String module,
  required String recordId,
  required String recordTitle,
  VoidCallback? onRequestSubmitted,
}) async {
  if (isAdmin) return true;
  final existing = await EditRequestService().getLatestRequestForRecord(module, recordId, forceRefresh: true);
  if (existing != null && existing.isApproved) return true;
  if (!context.mounted) return false;
  final submitted = await showRequestEditPermissionDialog(
    context,
    module: module,
    recordId: recordId,
    recordTitle: recordTitle,
    existingRequest: existing,
  );
  if (submitted && onRequestSubmitted != null) {
    onRequestSubmitted();
  }
  return false;
}
