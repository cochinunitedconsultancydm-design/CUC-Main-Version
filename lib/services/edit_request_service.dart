import 'dart:convert';
import 'package:amplify_api/amplify_api.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/ModelProvider.dart' as amplify_models;
import '../models/billing.dart';
import 'auth_service.dart';
import 'billing_service.dart';
import 'logging_service.dart';
import 'notification_service.dart';
import 'supabase_backup_service.dart';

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
  static const String cronJobKey = 'EDIT_REQUEST';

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
    final curCompact = cur.replaceAll(RegExp(r'\s+'), '');
    final reqBy = item.requestedBy.toLowerCase().trim();
    final reqByCompact = reqBy.replaceAll(RegExp(r'\s+'), '');
    final reqName = item.requestedByName.toLowerCase().trim();
    final reqNameCompact = reqName.replaceAll(RegExp(r'\s+'), '');
    return (reqBy.isNotEmpty &&
            (reqBy == cur ||
                reqByCompact == curCompact ||
                cur.contains(reqBy) ||
                reqBy.contains(cur) ||
                curCompact.contains(reqByCompact) ||
                reqByCompact.contains(curCompact))) ||
        (reqName.isNotEmpty &&
            (reqName == cur ||
                reqNameCompact == curCompact ||
                cur.contains(reqName) ||
                reqName.contains(cur) ||
                curCompact.contains(reqNameCompact) ||
                reqNameCompact.contains(curCompact)));
  }

  static String _dedupeKey(EditRequestItem item) {
    return '${item.module.toLowerCase()}|${item.recordId}|${item.requestedAt.isNotEmpty ? item.requestedAt.substring(0, item.requestedAt.length > 16 ? 16 : item.requestedAt.length) : ""}|${item.requestedBy.toLowerCase()}';
  }

  EditRequestItem? _itemFromPayload(String id, Map<String, dynamic> parsed, {String fallbackTitle = 'Record', String fallbackAt = ''}) {
    final module = parsed['module']?.toString() ?? 'Record';
    final recordId = parsed['record_id']?.toString() ?? '';
    return EditRequestItem(
      id: id,
      module: module,
      recordId: recordId,
      recordTitle: parsed['record_title']?.toString() ?? fallbackTitle,
      requestedBy: parsed['requested_by']?.toString() ?? 'staff',
      requestedByName: parsed['requested_by_name']?.toString() ?? parsed['requested_by']?.toString() ?? 'Staff',
      requestedById: int.tryParse(parsed['requested_by_id']?.toString() ?? ''),
      requestedAt: parsed['requested_at']?.toString() ?? fallbackAt,
      reasonCategory: parsed['reason_category']?.toString() ?? 'Edit Request',
      reasonDetails: parsed['reason_details']?.toString() ?? '',
      status: parsed['status']?.toString() ?? 'PENDING',
      reviewedBy: parsed['reviewed_by']?.toString(),
      reviewedAt: parsed['reviewed_at']?.toString(),
      reviewRemarks: parsed['review_remarks']?.toString(),
    );
  }

  Future<List<EditRequestItem>> getAllRequests({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cache.isNotEmpty &&
        _lastFetchAt != null &&
        DateTime.now().difference(_lastFetchAt!).inSeconds < 10) {
      return _cache;
    }

    final Map<String, EditRequestItem> byKey = {};
    final sb = SupabaseBackupService();

    void putItem(EditRequestItem item) {
      final k = '${item.module.toLowerCase()}|${item.recordId}|${item.requestedBy.toLowerCase()}';
      final existing = byKey[k];
      if (existing == null) {
        byKey[k] = item;
        return;
      }
      final existingRecovered = existing.id.startsWith('ACTLOG:');
      final newRecovered = item.id.startsWith('ACTLOG:');

      // Never let a recovered activity log override an authoritative record unless much newer
      if (existingRecovered && !newRecovered) {
        if (!item.isPending || existing.requestedAt.compareTo(item.requestedAt) <= 0) {
          byKey[k] = item;
          return;
        }
      } else if (!existingRecovered && newRecovered) {
        if (item.requestedAt.compareTo(existing.requestedAt) <= 0) {
          return;
        }
      }

      // Same submission mirrored across stores (identical requestedAt): prefer reviewed over PENDING, SysCronLogs over SB:
      if (item.requestedAt == existing.requestedAt) {
        if (!item.isPending && existing.isPending) {
          byKey[k] = item;
        } else if (item.isPending == existing.isPending && existing.id.startsWith('SB:') && !item.id.startsWith('SB:')) {
          byKey[k] = item;
        }
        return;
      }

      // Different submissions: strictly keep the newer request
      if (item.requestedAt.compareTo(existing.requestedAt) > 0) {
        byKey[k] = item;
      }
    }

    // 1. Fast read from DynamoDB SysCronLogs (small table, < 250ms)
    try {
      String? nextToken;
      do {
        final req = ModelQueries.list(
          amplify_models.SysCronLogs.classType,
          where: amplify_models.SysCronLogs.JOB_NAME.eq(cronJobKey),
          limit: 1000,
          authorizationMode: APIAuthorizationType.userPools,
        );
        final res = await Amplify.API
            .query(
              request: nextToken == null
                  ? req
                  : GraphQLRequest<PaginatedResult<amplify_models.SysCronLogs>>(
                      document: req.document,
                      variables: {...req.variables, 'nextToken': nextToken},
                      modelType: req.modelType,
                      decodePath: req.decodePath,
                    ),
            )
            .response;
        final pageItems = res.data?.items.whereType<amplify_models.SysCronLogs>() ?? [];
        for (final row in pageItems) {
          if (row.last_run_date == null || row.last_run_date!.isEmpty) continue;
          try {
            final parsed = jsonDecode(row.last_run_date!);
            if (parsed is Map<String, dynamic>) {
              final item = _itemFromPayload(row.id, parsed);
              if (item != null) putItem(item);
            }
          } catch (_) {}
        }
        nextToken = res.data?.nextToken;
      } while (nextToken != null);
    } catch (e) {
      debugPrint('EditRequestService SysCronLogs fetch error: $e');
    }

    // 2. Fast read from Supabase notifications where type == 'EDIT_REQUEST' (< 150ms)
    try {
      final uri = Uri.parse(
        '${sb.supabaseUrl}/rest/v1/notifications?type=eq.$notificationType&select=*&order=id.desc&limit=500',
      );
      final res = await http.get(uri, headers: sb.restHeaders).timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final List<dynamic> rows = jsonDecode(res.body) as List<dynamic>;
        for (final row in rows) {
          if (row is! Map<String, dynamic>) continue;
          final msg = row['message']?.toString();
          if (msg == null || msg.isEmpty) continue;
          try {
            final parsed = jsonDecode(msg);
            if (parsed is Map<String, dynamic>) {
              final item = _itemFromPayload(
                'SB:${row['id']}',
                parsed,
                fallbackTitle: row['title']?.toString() ?? 'Record',
                fallbackAt: row['created_at']?.toString() ?? '',
              );
              if (item != null) putItem(item);
            }
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('EditRequestService Supabase notifications fetch error: $e');
    }

    // 3. Recover pre-existing Edit Requests from ActivityLogs (e.g. requests logged while Notifications scan timed out)
    try {
      final uri = Uri.parse(
        '${sb.supabaseUrl}/rest/v1/activity_logs?action=ilike.*EDIT_REQUEST*&select=*&order=id.desc&limit=200',
      );
      final res = await http.get(uri, headers: sb.restHeaders).timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final List<dynamic> logs = jsonDecode(res.body) as List<dynamic>;
        final userMap = await sb.getAllUsersData();
        final Map<int, String> idToName = {};
        for (final u in userMap) {
          final uid = int.tryParse(u['id']?.toString() ?? '');
          if (uid != null) {
            idToName[uid] = (u['name'] ?? u['username'] ?? 'Staff').toString();
          }
        }

        // First collect latest reviewed timestamp per target from ActivityLogs
        final Map<String, String> latestReviewAtByTarget = {};
        for (final l in logs) {
          if (l is! Map<String, dynamic>) continue;
          final act = l['action']?.toString() ?? '';
          if (act == 'EDIT_REQUEST_APPROVED' || act == 'EDIT_REQUEST_REJECTED') {
            final tk = '${l['target_type']?.toString().toLowerCase()}|${l['target_id']}';
            final createdAt = l['created_at']?.toString() ?? '';
            final prev = latestReviewAtByTarget[tk];
            if (prev == null || createdAt.compareTo(prev) > 0) {
              latestReviewAtByTarget[tk] = createdAt;
            }
          }
        }

        for (final l in logs) {
          if (l is! Map<String, dynamic>) continue;
          if (l['action']?.toString() != 'EDIT_REQUEST_SUBMITTED') continue;
          final module = l['target_type']?.toString() ?? 'Record';
          final recordId = l['target_id']?.toString() ?? '';
          final tk = '${module.toLowerCase()}|$recordId';
          final submitAt = l['created_at']?.toString() ?? '';
          final revAt = latestReviewAtByTarget[tk];
          if (revAt != null && revAt.compareTo(submitAt) >= 0) continue;

          final uid = int.tryParse(l['user_id']?.toString() ?? '');
          final detailsRaw = l['details']?.toString() ?? '';
          String title = recordId;
          String reasonCat = 'Edit Request';
          String reasonDet = detailsRaw;
          String reqBy = uid != null && idToName.containsKey(uid) ? idToName[uid]! : 'staff';

          final titleMatch = RegExp(r'Requested edit for "([\s\S]*?)"\. Reason: (.*)').firstMatch(detailsRaw);
          if (titleMatch != null) {
            title = titleMatch.group(1)?.trim() ?? recordId;
            final rest = titleMatch.group(2)?.replaceAll(RegExp(r'\s*\[User:[^\]]+\]\s*$'), '').trim() ?? '';
            final dashIdx = rest.indexOf(' - ');
            if (dashIdx > 0) {
              reasonCat = rest.substring(0, dashIdx).trim();
              reasonDet = rest.substring(dashIdx + 3).trim();
            } else if (rest.isNotEmpty) {
              reasonDet = rest;
            }
          }
          final userTagMatch = RegExp(r'\[User:\s*([^\]]+)\]').firstMatch(detailsRaw);
          if (userTagMatch != null) {
            reqBy = userTagMatch.group(1)?.trim() ?? reqBy;
          }

          final recovered = EditRequestItem(
            id: 'ACTLOG:${l['id']}',
            module: module,
            recordId: recordId,
            recordTitle: title,
            requestedBy: reqBy,
            requestedByName: reqBy,
            requestedById: uid,
            requestedAt: l['created_at']?.toString() ?? '',
            reasonCategory: reasonCat,
            reasonDetails: reasonDet,
            status: 'PENDING',
          );
          final k = '${recovered.module.toLowerCase()}|${recovered.recordId}|${recovered.requestedBy.toLowerCase()}';
          byKey.putIfAbsent(k, () => recovered);
        }
      }
    } catch (e) {
      debugPrint('EditRequestService ActivityLogs recovery error: $e');
    }

    // 4. Fetch Billing edit requests stored on Billings.data['edit_request']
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
              final item = EditRequestItem(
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
              );
              putItem(item);
            }
          } catch (_) {}
        }
        nextToken = res.data?.nextToken;
      } while (nextToken != null);
    } catch (e) {
      debugPrint('EditRequestService billing fetch error: $e');
    }

    final items = byKey.values.toList();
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
    var curName = prefs.getString('user_name') ??
        prefs.getString('current_user_name') ??
        (await AuthService().getUserName()) ??
        '';
    var curId = await AuthService().getUserId();
    if ((curId == null || curId <= 0) && curName.isNotEmpty) {
      curId = await SupabaseBackupService().getUserIdByUsername(curName);
    }

    final Map<String, EditRequestItem> byRecord = {};
    for (final item in all) {
      if (item.module.toLowerCase() != module.toLowerCase()) continue;
      if (!_matchesUser(item, curName, curId)) continue;
      final existing = byRecord[item.recordId];
      if (existing == null) {
        byRecord[item.recordId] = item;
      } else if (item.requestedAt == existing.requestedAt) {
        if (!item.isPending && existing.isPending) {
          byRecord[item.recordId] = item;
        }
      } else if (item.requestedAt.compareTo(existing.requestedAt) > 0) {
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

  Future<void> _mirrorEditRequestToSupabase(Map<String, dynamic> payload, String module, String recordTitle, String nowStr) async {
    try {
      final sb = SupabaseBackupService();
      final targetRecId = payload['record_id']?.toString() ?? '';
      final targetReqAt = payload['requested_at']?.toString() ?? '';

      // Update matching existing EDIT_REQUEST row in Supabase if present to avoid duplicates
      try {
        final findRes = await http
            .get(
              Uri.parse('${sb.supabaseUrl}/rest/v1/notifications?type=eq.$notificationType&select=id,message&order=id.desc&limit=100'),
              headers: sb.restHeaders,
            )
            .timeout(const Duration(seconds: 6));
        if (findRes.statusCode >= 200 && findRes.statusCode < 300) {
          final rows = jsonDecode(findRes.body) as List<dynamic>;
          for (final row in rows) {
            if (row is! Map<String, dynamic>) continue;
            final msg = row['message']?.toString();
            if (msg == null || msg.isEmpty) continue;
            try {
              final decoded = jsonDecode(msg);
              if (decoded is Map &&
                  decoded['module']?.toString().toLowerCase() == module.toLowerCase() &&
                  decoded['record_id']?.toString() == targetRecId &&
                  decoded['requested_at']?.toString() == targetReqAt) {
                await http
                    .patch(
                      Uri.parse('${sb.supabaseUrl}/rest/v1/notifications?id=eq.${row['id']}'),
                      headers: sb.restHeaders,
                      body: jsonEncode({
                        'message': jsonEncode(payload),
                        'is_read': payload['status'] != 'PENDING',
                      }),
                    )
                    .timeout(const Duration(seconds: 6));
                return;
              }
            } catch (_) {}
          }
        }
      } catch (_) {}

      await http
          .post(
            Uri.parse('${sb.supabaseUrl}/rest/v1/notifications'),
            headers: sb.restHeaders,
            body: jsonEncode({
              'user_id': 1,
              'title': '$module • $recordTitle',
              'message': jsonEncode(payload),
              'type': notificationType,
              'is_read': payload['status'] != 'PENDING',
              'created_at': nowStr,
            }),
          )
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('EditRequestService Supabase mirror error: $e');
    }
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
      var userId = await AuthService().getUserId();
      if ((userId == null || userId <= 0) && userName.isNotEmpty) {
        userId = await SupabaseBackupService().getUserIdByUsername(userName);
      }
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
        amplify_models.Billings? bModel;
        final getReq = ModelQueries.get(
          amplify_models.Billings.classType,
          amplify_models.BillingsModelIdentifier(id: recordId),
        );
        final getRes = await Amplify.API.query(request: getReq).response;
        bModel = getRes.data;
        if (bModel == null) {
          final bReq = ModelQueries.list(
            amplify_models.Billings.classType,
            where: amplify_models.Billings.ID.eq(recordId),
            limit: 5,
          );
          final bRes = await Amplify.API.query(request: bReq).response;
          bModel = bRes.data?.items.whereType<amplify_models.Billings>().firstOrNull;
        }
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
        _cache = [created, ..._cache.where((e) => _dedupeKey(e) != _dedupeKey(created))];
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

      // 1. Write to SysCronLogs (small fast DynamoDB table)
      String createdId = amplify_core_uuidFallback();
      bool savedDynamo = false;
      try {
        final cronLog = amplify_models.SysCronLogs(
          job_name: cronJobKey,
          last_run_date: jsonEncode(payload),
        );
        final res = await Amplify.API
            .mutate(
              request: ModelMutations.create(
                cronLog,
                authorizationMode: APIAuthorizationType.userPools,
              ),
            )
            .response;
        if (!res.hasErrors && res.data != null) {
          createdId = res.data!.id;
          savedDynamo = true;
        } else {
          debugPrint('EditRequestService SysCronLogs create errors: ${res.errors}');
        }
      } catch (e) {
        debugPrint('EditRequestService SysCronLogs create exception: $e');
      }

      // 2. Also mirror to Supabase notifications (with non-null user_id = 1)
      await _mirrorEditRequestToSupabase(payload, module, recordTitle, nowStr);

      if (!savedDynamo) {
        // Check if Supabase saved it even if AppSync failed
        debugPrint('EditRequestService stored via Supabase mirror fallback.');
      }

      final created = EditRequestItem(
        id: createdId,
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

  static String amplify_core_uuidFallback() => amplify_models.SysCronLogs().id;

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

      if (item.module == 'Billing') {
        Map<String, dynamic> d = Map<String, dynamic>.from(item.billing?.data ?? {});
        if (item.billing == null) {
          final getRes = await Amplify.API
              .query(
                request: ModelQueries.get(
                  amplify_models.Billings.classType,
                  amplify_models.BillingsModelIdentifier(id: item.recordId),
                ),
              )
              .response;
          if (getRes.data?.data != null && getRes.data!.data!.isNotEmpty) {
            try {
              d = Map<String, dynamic>.from(jsonDecode(getRes.data!.data!) as Map);
            } catch (_) {}
          }
        }
        final existingReq = d['edit_request'] is Map
            ? Map<String, dynamic>.from(d['edit_request'] as Map)
            : Map<String, dynamic>.from(item.toPayloadJson());
        d['edit_request'] = {
          ...existingReq,
          'status': newStatus,
          'reviewed_by': adminName,
          'reviewed_at': nowStr,
          'review_remarks': remarks,
        };
        await BillingService().updateBilling(item.recordId, {'data': d});
      } else {
        final updatedPayload = Map<String, dynamic>.from(item.toPayloadJson())
          ..['status'] = newStatus
          ..['reviewed_by'] = adminName
          ..['reviewed_at'] = nowStr
          ..['review_remarks'] = remarks;

        if (item.id.startsWith('SB:')) {
          final sbId = item.id.substring(3);
          final sb = SupabaseBackupService();
          await http
              .patch(
                Uri.parse('${sb.supabaseUrl}/rest/v1/notifications?id=eq.$sbId'),
                headers: sb.restHeaders,
                body: jsonEncode({
                  'message': jsonEncode(updatedPayload),
                  'is_read': true,
                }),
              )
              .timeout(const Duration(seconds: 8));
          // Also persist in SysCronLogs so AppSync stays authoritative
          final cronLog = amplify_models.SysCronLogs(
            job_name: cronJobKey,
            last_run_date: jsonEncode(updatedPayload),
          );
          await Amplify.API
              .mutate(request: ModelMutations.create(cronLog, authorizationMode: APIAuthorizationType.userPools))
              .response;
        } else if (item.id.startsWith('ACTLOG:')) {
          // Persist review into SysCronLogs + Supabase so both requester & Admin see decision immediately
          final cronLog = amplify_models.SysCronLogs(
            job_name: cronJobKey,
            last_run_date: jsonEncode(updatedPayload),
          );
          final res = await Amplify.API
              .mutate(request: ModelMutations.create(cronLog, authorizationMode: APIAuthorizationType.userPools))
              .response;
          if (res.hasErrors) {
            debugPrint('EditRequestService ACTLOG review create error: ${res.errors}');
          }
          await _mirrorEditRequestToSupabase(updatedPayload, item.module, item.recordTitle, nowStr);
        } else {
          final req = ModelQueries.list(
            amplify_models.SysCronLogs.classType,
            where: amplify_models.SysCronLogs.ID.eq(item.id),
            limit: 5,
            authorizationMode: APIAuthorizationType.userPools,
          );
          final res = await Amplify.API.query(request: req).response;
          final existingLog = res.data?.items.whereType<amplify_models.SysCronLogs>().firstOrNull;
          if (existingLog != null) {
            final updated = existingLog.copyWith(last_run_date: jsonEncode(updatedPayload));
            final upRes = await Amplify.API
                .mutate(request: ModelMutations.update(updated, authorizationMode: APIAuthorizationType.userPools))
                .response;
            if (upRes.hasErrors) {
              debugPrint('EditRequestService SysCronLogs update error: ${upRes.errors}');
              return false;
            }
          }
          await _mirrorEditRequestToSupabase(updatedPayload, item.module, item.recordTitle, nowStr);
        }
      }

      int? targetUserId = item.requestedById;
      if ((targetUserId == null || targetUserId <= 0) && item.requestedBy.isNotEmpty) {
        targetUserId = await SupabaseBackupService().getUserIdByUsername(item.requestedBy);
      }
      if (targetUserId != null && targetUserId > 0) {
        await NotificationService().sendNotification(
          userId: targetUserId,
          title: approve
              ? 'Edit Request Accepted (${item.module})'
              : 'Edit Request Rejected (${item.module})',
          message: approve
              ? 'Admin accepted your edit request for "${item.recordTitle}".'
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
