import 'dart:convert';
import 'package:amplify_api/amplify_api.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/ModelProvider.dart' as amplify_models;
import '../models/billing.dart';
import 'auth_service.dart';
import 'backup_aware_api.dart';
import 'billing_service.dart';
import 'logging_service.dart';
import 'notification_service.dart';

class EditRequestItem {
  final String id;
  final String module;
  final String recordId;
  final String recordTitle;
  final String requestedBy;
  final String requestedByName;
  final int? requestedById;
  final String requestedAt;
  final String reasonCategory;
  final String reasonDetails;
  final String status; // 'PENDING', 'APPROVED', 'REJECTED'
  final String? reviewedBy;
  final String? reviewedAt;
  final String? reviewRemarks;
  final Billing? billing;

  const EditRequestItem({
    required this.id,
    required this.module,
    required this.recordId,
    required this.recordTitle,
    required this.requestedBy,
    required this.requestedByName,
    this.requestedById,
    required this.requestedAt,
    required this.reasonCategory,
    required this.reasonDetails,
    required this.status,
    this.reviewedBy,
    this.reviewedAt,
    this.reviewRemarks,
    this.billing,
  });

  bool get isPending => status == 'PENDING';
  bool get isApproved => status == 'APPROVED';
  bool get isRejected => status == 'REJECTED';

  Map<String, dynamic> toPayloadJson() => {
        'module': module,
        'record_id': recordId,
        'record_title': recordTitle,
        'requested_by': requestedBy,
        'requested_by_name': requestedByName,
        'requested_by_id': requestedById,
        'requested_at': requestedAt,
        'reason_category': reasonCategory,
        'reason_details': reasonDetails,
        'status': status,
        'reviewed_by': reviewedBy,
        'reviewed_at': reviewedAt,
        'review_remarks': reviewRemarks,
      };
}

class EditRequestService {
  static final EditRequestService _instance = EditRequestService._internal();
  factory EditRequestService() => _instance;
  EditRequestService._internal();

  static const String notificationType = 'EDIT_REQUEST';

  static const List<String> defaultReasonCategories = [
    'Correction in details / typo',
    'Wrong amount / fee entered',
    'Client details / name change',
    'Wrong date / deadline',
    'Update attached files / documents',
    'Assignment / status correction',
    'Other reason',
  ];

  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  List<EditRequestItem> _cache = [];
  DateTime? _lastFetchAt;

  static bool _matchesUser(EditRequestItem item, String? currentUserName, int? currentUserId) {
    if (currentUserId != null &&
        currentUserId > 0 &&
        item.requestedById != null &&
        item.requestedById! > 0 &&
        item.requestedById == currentUserId) {
      return true;
    }
    final cur = (currentUserName ?? '').toLowerCase().trim();
    if (cur.isEmpty) return false;
    final reqBy = item.requestedBy.toLowerCase().trim();
    final reqName = item.requestedByName.toLowerCase().trim();
    return (reqBy.isNotEmpty && (reqBy == cur || cur.contains(reqBy) || reqBy.contains(cur))) ||
        (reqName.isNotEmpty && (reqName == cur || cur.contains(reqName) || reqName.contains(cur)));
  }

  Future<List<EditRequestItem>> getAllRequests({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cache.isNotEmpty &&
        _lastFetchAt != null &&
        DateTime.now().difference(_lastFetchAt!).inSeconds < 15) {
      return _cache;
    }

    final List<EditRequestItem> items = [];

    // 1. Fetch Notification-backed module edit requests (paginated)
    try {
      String? nextToken;
      do {
        final req = ModelQueries.list(
          amplify_models.Notifications.classType,
          where: amplify_models.Notifications.TYPE.eq(notificationType),
          limit: 1000,
        );
        final res = await Amplify.API
            .query(
              request: nextToken == null
                  ? req
                  : GraphQLRequest<PaginatedResult<amplify_models.Notifications>>(
                      document: req.document,
                      variables: {...req.variables, 'nextToken': nextToken},
                      modelType: req.modelType,
                      decodePath: req.decodePath,
                    ),
            )
            .response;
        final pageItems = res.data?.items.whereType<amplify_models.Notifications>() ?? [];
        for (final n in pageItems) {
          if (n.message == null || n.message!.isEmpty) continue;
          try {
            final parsed = jsonDecode(n.message!);
            if (parsed is Map<String, dynamic>) {
              items.add(EditRequestItem(
                id: n.id,
                module: parsed['module']?.toString() ?? 'Record',
                recordId: parsed['record_id']?.toString() ?? '',
                recordTitle: parsed['record_title']?.toString() ?? n.title ?? 'Record',
                requestedBy: parsed['requested_by']?.toString() ?? 'staff',
                requestedByName: parsed['requested_by_name']?.toString() ?? 'Staff',
                requestedById: int.tryParse(parsed['requested_by_id']?.toString() ?? ''),
                requestedAt: parsed['requested_at']?.toString() ?? n.created_at ?? '',
                reasonCategory: parsed['reason_category']?.toString() ?? 'Edit Request',
                reasonDetails: parsed['reason_details']?.toString() ?? '',
                status: parsed['status']?.toString() ?? 'PENDING',
                reviewedBy: parsed['reviewed_by']?.toString(),
                reviewedAt: parsed['reviewed_at']?.toString(),
                reviewRemarks: parsed['review_remarks']?.toString(),
              ));
            }
          } catch (_) {}
        }
        nextToken = res.data?.nextToken;
      } while (nextToken != null);
    } catch (e) {
      debugPrint('EditRequestService notifications fetch error: $e');
    }

    // 2. Fetch Billing edit requests stored on Billings.data['edit_request']
    try {
      String? nextToken;
      do {
        final req = ModelQueries.list(amplify_models.Billings.classType, limit: 1000);
        final res = await Amplify.API
            .query(
              request: nextToken == null
                  ? req
                  : GraphQLRequest<PaginatedResult<amplify_models.Billings>>(
                      document: req.document,
                      variables: {...req.variables, 'nextToken': nextToken},
                      modelType: req.modelType,
                      decodePath: req.decodePath,
                    ),
            )
            .response;
        final bills = res.data?.items.whereType<amplify_models.Billings>() ?? [];
        for (final bModel in bills) {
          if (bModel.data == null || bModel.data!.isEmpty) continue;
          try {
            final bData = jsonDecode(bModel.data!);
            if (bData is Map && bData['edit_request'] is Map) {
              final er = Map<String, dynamic>.from(bData['edit_request'] as Map);
              final billingObj = Billing.fromMap(bModel.toJson());
              items.add(EditRequestItem(
                id: 'BILLING:${bModel.id}',
                module: 'Billing',
                recordId: bModel.id,
                recordTitle: '${bModel.invoice_no ?? bModel.type ?? "Bill"} • ${bModel.client_name ?? ""}',
                requestedBy: er['requested_by']?.toString() ?? 'staff',
                requestedByName: er['requested_by_name']?.toString() ?? er['requested_by']?.toString() ?? 'Staff',
                requestedById: int.tryParse(er['requested_by_id']?.toString() ?? ''),
                requestedAt: er['requested_at']?.toString() ?? bModel.created_at ?? '',
                reasonCategory: er['reason_category']?.toString() ?? 'Edit Request',
                reasonDetails: er['reason_details']?.toString() ?? '',
                status: er['status']?.toString() ?? 'PENDING',
                reviewedBy: er['reviewed_by']?.toString(),
                reviewedAt: er['reviewed_at']?.toString(),
                reviewRemarks: er['review_remarks']?.toString(),
                billing: billingObj,
              ));
            }
          } catch (_) {}
        }
        nextToken = res.data?.nextToken;
      } while (nextToken != null);
    } catch (e) {
      debugPrint('EditRequestService billing fetch error: $e');
    }

    items.sort((a, b) => b.requestedAt.compareTo(a.requestedAt));
    _cache = items;
    _lastFetchAt = DateTime.now();
    pendingCount.value = items.where((i) => i.isPending).length;
    return items;
  }

  Future<Map<String, EditRequestItem>> getModuleRequestsForCurrentUser(
    String module, {
    bool forceRefresh = false,
  }) async {
    final all = await getAllRequests(forceRefresh: forceRefresh);
    final prefs = await SharedPreferences.getInstance();
    final curName = prefs.getString('user_name') ?? prefs.getString('current_user_name') ?? '';
    final curId = await AuthService().getUserId();

    final Map<String, EditRequestItem> byRecord = {};
    for (final item in all) {
      if (item.module.toLowerCase() != module.toLowerCase()) continue;
      if (!_matchesUser(item, curName, curId)) continue;
      final existing = byRecord[item.recordId];
      if (existing == null) {
        byRecord[item.recordId] = item;
      } else if (item.isApproved && !existing.isApproved) {
        byRecord[item.recordId] = item;
      } else if (item.isPending && !existing.isApproved && !existing.isPending) {
        byRecord[item.recordId] = item;
      }
    }
    return byRecord;
  }

  Future<EditRequestItem?> getLatestRequestForRecord(
    String module,
    String recordId, {
    bool forceRefresh = false,
  }) async {
    final map = await getModuleRequestsForCurrentUser(module, forceRefresh: forceRefresh);
    return map[recordId];
  }

  Future<bool> canEditRecord(
    String module,
    String recordId, {
    bool? isAdminOverride,
  }) async {
    final isAdmin = isAdminOverride ?? await AuthService().isAdmin();
    if (isAdmin) return true;
    final req = await getLatestRequestForRecord(module, recordId);
    return req != null && req.isApproved;
  }

  Future<EditRequestItem?> submitRequest({
    required String module,
    required String recordId,
    required String recordTitle,
    required String reasonCategory,
    required String reasonDetails,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final userName = prefs.getString('user_name') ??
          prefs.getString('current_user_name') ??
          (await AuthService().getUserName()) ??
          'staff';
      final userId = await AuthService().getUserId();
      final nowStr = DateTime.now().toIso8601String();

      final payload = {
        'module': module,
        'record_id': recordId,
        'record_title': recordTitle,
        'requested_by': userName,
        'requested_by_name': userName,
        'requested_by_id': userId,
        'requested_at': nowStr,
        'reason_category': reasonCategory,
        'reason_details': reasonDetails,
        'status': 'PENDING',
      };

      if (module == 'Billing') {
        final bReq = ModelQueries.list(
          amplify_models.Billings.classType,
          where: amplify_models.Billings.ID.eq(recordId),
          limit: 5,
        );
        final bRes = await Amplify.API.query(request: bReq).response;
        final bModel = bRes.data?.items.whereType<amplify_models.Billings>().firstOrNull;
        if (bModel == null) return null;
        final existingData = bModel.data != null && bModel.data!.isNotEmpty
            ? Map<String, dynamic>.from(jsonDecode(bModel.data!) as Map)
            : <String, dynamic>{};
        existingData['edit_request'] = payload;
        await BillingService().updateBilling(bModel.id, {'data': existingData});

        final created = EditRequestItem(
          id: 'BILLING:${bModel.id}',
          module: 'Billing',
          recordId: bModel.id,
          recordTitle: recordTitle,
          requestedBy: userName,
          requestedByName: userName,
          requestedById: userId,
          requestedAt: nowStr,
          reasonCategory: reasonCategory,
          reasonDetails: reasonDetails,
          status: 'PENDING',
          billing: Billing.fromMap(bModel.toJson()),
        );
        _cache = [created, ..._cache.where((e) => e.id != created.id)];
        pendingCount.value = _cache.where((i) => i.isPending).length;
        await NotificationService().notifyAdmins(
          title: 'Edit Request: Billing',
          message: '$userName requested edit access for "$recordTitle" ($reasonCategory).',
          type: 'info',
        );
        await LoggingService().logAction(
          action: 'INVOICE_EDIT_REQUESTED',
          targetType: 'Invoice',
          targetId: bModel.invoice_no ?? recordId,
          details: 'Staff $userName requested edit. Reason: $reasonCategory - $reasonDetails',
        );
        return created;
      }

      final notif = amplify_models.Notifications(
        user_id: null,
        title: '$module • $recordTitle',
        message: jsonEncode(payload),
        type: notificationType,
        is_read: false,
        created_at: nowStr,
      );

      final res = await BackupAwareApi().create(notif);
      if (res.hasErrors || res.data == null) {
        debugPrint('EditRequestService submitRequest errors: ${res.errors}');
        return null;
      }

      final created = EditRequestItem(
        id: res.data!.id,
        module: module,
        recordId: recordId,
        recordTitle: recordTitle,
        requestedBy: userName,
        requestedByName: userName,
        requestedById: userId,
        requestedAt: nowStr,
        reasonCategory: reasonCategory,
        reasonDetails: reasonDetails,
        status: 'PENDING',
      );

      _cache = [created, ..._cache.where((e) => e.id != created.id)];
      pendingCount.value = _cache.where((i) => i.isPending).length;

      await NotificationService().notifyAdmins(
        title: 'Edit Request: $module',
        message: '$userName requested edit access for "$recordTitle" ($reasonCategory).',
        type: 'info',
      );

      await LoggingService().logAction(
        action: 'EDIT_REQUEST_SUBMITTED',
        targetType: module,
        targetId: recordId,
        details: 'Requested edit for "$recordTitle". Reason: $reasonCategory - $reasonDetails',
      );

      return created;
    } catch (e) {
      debugPrint('EditRequestService submitRequest exception: $e');
      return null;
    }
  }

  Future<bool> reviewRequest(
    EditRequestItem item, {
    required bool approve,
    String remarks = '',
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final adminName = prefs.getString('user_name') ??
          prefs.getString('current_user_name') ??
          (await AuthService().getUserName()) ??
          'Admin';
      final nowStr = DateTime.now().toIso8601String();
      final newStatus = approve ? 'APPROVED' : 'REJECTED';

      if (item.module == 'Billing' && item.billing != null) {
        final b = item.billing!;
        final d = Map<String, dynamic>.from(b.data ?? {});
        final existingReq = d['edit_request'] is Map
            ? Map<String, dynamic>.from(d['edit_request'] as Map)
            : <String, dynamic>{};
        d['edit_request'] = {
          ...existingReq,
          'status': newStatus,
          'reviewed_by': adminName,
          'reviewed_at': nowStr,
          'review_remarks': remarks,
        };
        await BillingService().updateBilling(b.id!, {'data': d});
      } else {
        final req = ModelQueries.list(
          amplify_models.Notifications.classType,
          where: amplify_models.Notifications.ID.eq(item.id),
          limit: 10,
        );
        final res = await Amplify.API.query(request: req).response;
        final existingNotif = res.data?.items.whereType<amplify_models.Notifications>().firstOrNull;
        if (existingNotif == null) return false;

        Map<String, dynamic> payload = {};
        try {
          final parsed = jsonDecode(existingNotif.message ?? '{}');
          if (parsed is Map<String, dynamic>) payload = parsed;
        } catch (_) {
          payload = item.toPayloadJson();
        }
        payload['status'] = newStatus;
        payload['reviewed_by'] = adminName;
        payload['reviewed_at'] = nowStr;
        payload['review_remarks'] = remarks;

        final updated = existingNotif.copyWith(
          message: jsonEncode(payload),
          is_read: true,
        );
        final upRes = await BackupAwareApi().update(updated);
        if (upRes.hasErrors) {
          debugPrint('EditRequestService reviewRequest update error: ${upRes.errors}');
          return false;
        }
      }

      // Notify requester if we know their integer user ID
      if (item.requestedById != null && item.requestedById! > 0) {
        await NotificationService().sendNotification(
          userId: item.requestedById!,
          title: approve
              ? 'Edit Request Approved (${item.module})'
              : 'Edit Request Rejected (${item.module})',
          message: approve
              ? 'Admin approved your edit request for "${item.recordTitle}".'
              : 'Admin rejected your edit request for "${item.recordTitle}". Remarks: $remarks',
          type: 'info',
        );
      }

      await LoggingService().logAction(
        action: approve ? 'EDIT_REQUEST_APPROVED' : 'EDIT_REQUEST_REJECTED',
        targetType: item.module,
        targetId: item.recordId,
        details: '${approve ? "Approved" : "Rejected"} edit request for "${item.recordTitle}" by ${item.requestedByName}${remarks.isNotEmpty ? " ($remarks)" : ""}',
      );

      await getAllRequests(forceRefresh: true);
      return true;
    } catch (e) {
      debugPrint('EditRequestService reviewRequest error: $e');
      return false;
    }
  }
}
