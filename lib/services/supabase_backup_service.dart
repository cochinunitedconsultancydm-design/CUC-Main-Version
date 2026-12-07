import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:amplify_api/amplify_api.dart';
import 'package:amplify_storage_s3/amplify_storage_s3.dart';
import '../models/ModelProvider.dart' as amplify_models;
/// Lightweight Supabase backup service.
/// Mirrors critical DynamoDB data to Supabase for disaster recovery.
class SupabaseBackupService {
  static final SupabaseBackupService _instance = SupabaseBackupService._();
  factory SupabaseBackupService() => _instance;
  SupabaseBackupService._();

  static const String _supabaseUrl = 'https://bzxtgiqjgfojblezdubd.supabase.co';
  static const String _supabaseKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJ6eHRnaXFqZ2ZvamJsZXpkdWJkIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjU3OTMxMzIsImV4cCI6MjA4MTM2OTEzMn0.E8IKI5PvnW9WoEX4EcXvcSVk0b74LGrrQhNhFX99Dxo';
  static const String _storageBucket = 'cuc-backups';

  String get supabaseUrl => _supabaseUrl;
  Map<String, String> get restHeaders => {
        'apikey': _supabaseKey,
        'Authorization': 'Bearer $_supabaseKey',
        'Content-Type': 'application/json',
      };

  bool _isSyncingFiles = false;
  DateTime? _bucketUnavailableUntil;

  /// Table name mapping from DynamoDB model names to Supabase table names.
  static const Map<String, String> _tableMap = {
    'Clients': 'clients',
    'Billings': 'billings',
    'Tasks': 'tasks',
    'Deals': 'deals',
    'Users': 'users',
    'Messages': 'messages',
    'StaffAttendance': 'staff_attendance',
    'ClientDocuments': 'client_documents',
    'ActivityLogs': 'activity_logs',
    'InwardPosts': 'inward_posts',
    'UserSessions': 'user_sessions',
    'Notifications': 'notifications',

    'ClientLicenses': 'client_licenses',
    'LicenseTypes': 'license_types',
    'LicenseBilling': 'license_billing',
    'DealActivities': 'deal_activities',
    'CompanyBills': 'company_bills',
    'Checklists': 'checklists',
  };


  /// Known columns per Supabase table — only these fields will be sent.
  /// This prevents 400 errors when DynamoDB has fields that Supabase doesn't.
  static const Map<String, List<String>> _knownColumns = {
    'users': ['id', 'username', 'password', 'role', 'name', 'created_at', 'last_seen', 'email', 'wedding_anniversary'],
    'clients': [
      'id', 'name', 'email', 'phone', 'address', 'created_at', 'type_of_work',
      'case_number', 'dob', 'review_rating', 'file_no', 'file_date',
      'is_contacted', 'managed_by', 'balance_due'
    ],
    'billings': ['id', 'client_name', 'invoice_no', 'date', 'amount', 'type', 'category', 'authorities', 'status', 'created_at', 'data'],
    'tasks': [
      'id', 'title', 'description', 'assigned_to', 'assigned_by', 'status',
      'due_date', 'created_at', 'location', 'client_name', 'phone_number', 'updated_at'
    ],
    'deals': [
      'id', 'name', 'client_id', 'client_name', 'contact_info', 'company',
      'work_type', 'stage', 'responsible_id', 'responsible_name', 'amount',
      'currency', 'pipeline', 'priority', 'description', 'created_at',
      'updated_at', 'closed_at', 'is_won', 'reg_fee_required', 'files_received',
      'contact_status', 'files_asked', 'est_amount_work', 'create_invoice_share',
      'expense_spent', 'upload_invoice_path', 'send_to_customer', 'register_no',
      'invoice_amount', 'payment_type', 'drive_link', 'billing_id', 'quotation_id',
      'payment_received', 'part_payment_amount', 'noc_obtained', 'referred_by',
      'expenses_list'
    ],
    'messages': ['id', 'sender_id', 'receiver_id', 'content', 'is_read', 'created_at', 'attachment_type', 'attachment_id'],
    'staff_attendance': ['id', 'user_id', 'check_in_time', 'check_out_time', 'attendance_date'],
    'client_documents': ['id', 'client_id', 'client_name', 'document_name', 'storage_path', 'og_copy', 'remarks', 'created_at'],
    'activity_logs': ['id', 'user_id', 'action', 'target_type', 'target_id', 'details', 'created_at'],
    'inward_posts': ['id', 'date', 'from_whom', 'to_whom', 'subject', 'reference_no', 'data'],
    'user_sessions': ['id', 'user_id', 'login_time', 'logout_time', 'ip_address', 'is_active', 'status', 'active_seconds', 'idle_seconds'],
    'notifications': ['id', 'user_id', 'title', 'message', 'type', 'is_read', 'created_at', 'deal_id', 'task_id'],
    'client_licenses': ['id', 'client_id', 'license_type_id', 'file_no', 'service_date', 'expiry_date', 'status', 'notes', 'created_at', 'updated_at', 'manual_client_name'],
    'license_types': ['id', 'name', 'description', 'data'],
    'license_billing': ['id', 'client_name', 'license_type', 'amount', 'date', 'status', 'data'],
    'deal_activities': ['id', 'deal_id', 'type', 'title', 'description', 'created_by', 'created_at', 'due_date', 'is_completed'],
    'company_bills': ['id', 'category', 'title', 'amount', 'bill_date', 'status', 'description', 'spent_by', 'spent_by_name', 'created_at'],
    'checklists': ['id', 'title', 'description', 'manager_id', 'responsible_id', 'status', 'remarks', 'reason', 'due_date', 'created_at', 'updated_at'],
  };

  Map<String, String> get _headers => {
        'apikey': _supabaseKey,
        'Authorization': 'Bearer $_supabaseKey',
        'Content-Type': 'application/json',
        'Prefer': 'resolution=merge-duplicates',
      };

  /// Filter data to only include columns that exist in the Supabase table.
  Map<String, dynamic> _filterToKnownColumns(String table, Map<String, dynamic> data) {
    final known = _knownColumns[table];
    if (known == null) return data; // No whitelist, send as-is
    final filtered = <String, dynamic>{};
    for (final key in known) {
      if (data.containsKey(key)) {
        filtered[key] = data[key];
      }
    }
    return filtered;
  }

  /// Backup a single record to Supabase (upsert).
  /// [modelName] is the DynamoDB model name (e.g. 'Clients').
  /// [data] is a Map of the record fields.
  Future<bool> backupRecord(String modelName, Map<String, dynamic> data, {int retryCount = 0}) async {
    final table = _tableMap[modelName];
    if (table == null) {
      debugPrint('Supabase backup: No mapping for $modelName');
      return false;
    }

    try {
      // Clean data: remove Amplify-specific fields
      final cleanData = Map<String, dynamic>.from(data)
        ..remove('__typename')
        ..remove('createdAt')
        ..remove('updatedAt');

      if (modelName == 'Users' && cleanData['password'] == null) {
        cleanData['password'] = 'managed_by_cognito';
      }

      // If user_id is 0 or '0', convert to null so it does not violate foreign key constraints in Supabase
      if (cleanData.containsKey('user_id') && (cleanData['user_id'] == 0 || cleanData['user_id'] == '0')) {
        cleanData['user_id'] = null;
      }

      // Convert ID to int if it's a numeric string (Supabase uses int IDs for some tables)
      if (cleanData['id'] != null) {
        final idVal = int.tryParse(cleanData['id'].toString());
        if (idVal != null) {
          cleanData['id'] = idVal;
        } else {
          // Keep UUIDs for tables that use UUID primary keys.
          // Drop UUIDs for tables like Notifications, ActivityLogs that use BIGSERIAL integer IDs.
          final uuidTables = ['Deals', 'Tasks', 'Contacts', 'ClientLicenses', 'LicenseTypes', 'DealActivities', 'Billings'];
          if (uuidTables.contains(modelName)) {
            cleanData['id'] = cleanData['id'].toString();
          } else {
            cleanData.remove('id');
          }
        }
      }

      // Filter to only include columns that exist in the Supabase table
      final filteredData = _filterToKnownColumns(table, cleanData);

      String url = '$_supabaseUrl/rest/v1/$table';
      if (modelName == 'Users') {
        url += '?on_conflict=username';
      }

      final response = await http.post(
        Uri.parse(url),
        headers: _headers,
        body: jsonEncode(filteredData),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return true;
      } else {
        if (retryCount < 3 && response.statusCode == 409 && response.body.contains('23503')) {
          final resolved = await _resolveForeignKeyAndRetry(modelName, data, response.body, retryCount);
          if (resolved) return true;
        }
        debugPrint('Supabase backup failed for $modelName: ${response.statusCode} ${response.body}');
        return false;
      }
    } catch (e) {
      debugPrint('Supabase backup error for $modelName: $e');
      return false;
    }
  }

  /// Backup multiple records to Supabase (batch upsert).
  Future<bool> backupRecords(String modelName, List<Map<String, dynamic>> records, {int retryCount = 0}) async {
    final table = _tableMap[modelName];
    if (table == null) return false;

    try {
      final cleanRecords = records.map((data) {
        final clean = Map<String, dynamic>.from(data)
          ..remove('__typename')
          ..remove('createdAt')
          ..remove('updatedAt');
        
        if (modelName == 'Users' && clean['password'] == null) {
          clean['password'] = 'managed_by_cognito';
        }

        if (clean['id'] != null) {
          final idVal = int.tryParse(clean['id'].toString());
          if (idVal != null) {
            clean['id'] = idVal;
          } else {
            final uuidTables = ['Deals', 'Tasks', 'Contacts', 'ClientLicenses', 'LicenseTypes', 'DealActivities', 'Billings'];
            if (uuidTables.contains(modelName)) {
              clean['id'] = clean['id'].toString();
            } else {
              clean.remove('id');
            }
          }
        }
        return clean;
      }).toList();

      // Filter to only include columns that exist in the Supabase table
      final filteredRecords = cleanRecords.map((r) => _filterToKnownColumns(table, r)).toList();

      String url = '$_supabaseUrl/rest/v1/$table';
      if (modelName == 'Users') {
        url += '?on_conflict=username';
      }

      final response = await http.post(
        Uri.parse(url),
        headers: _headers,
        body: jsonEncode(filteredRecords),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        debugPrint('Supabase backup: ${records.length} records backed up to $table');
        return true;
      } else {
        debugPrint('Supabase batch backup failed for $modelName: ${response.statusCode} ${response.body}');
        return false;
      }
    } catch (e) {
      debugPrint('Supabase batch backup error for $modelName: $e');
      return false;
    }
  }

  Future<bool> _resolveForeignKeyAndRetry(String modelName, Map<String, dynamic> data, String errorBody, int retryCount) async {
    try {
      bool resolvedAny = false;

      // 1. Deal
      if ((errorBody.contains('deal_id') || errorBody.contains('deals')) && data['deal_id'] != null) {
        final dealIdStr = data['deal_id'].toString();
        debugPrint('Supabase backup: resolving missing foreign key deal_id = $dealIdStr');
        final req = ModelQueries.list(amplify_models.Deals.classType, where: amplify_models.Deals.ID.eq(dealIdStr), limit: 10000);
        final res = await Amplify.API.query(request: req).response;
        final items = (res.data?.items ?? []).whereType<amplify_models.Deals>().toList() ?? [];
        if (items.isNotEmpty) {
          final parentBackedUp = await backupRecord('Deals', items.first.toJson(), retryCount: retryCount + 1);
          if (parentBackedUp) resolvedAny = true;
        } else {
          debugPrint('Supabase backup: Deal $dealIdStr not found in Amplify.');
        }
      }

      // 2. Task
      if ((errorBody.contains('task_id') || errorBody.contains('tasks')) && data['task_id'] != null) {
        final taskIdStr = data['task_id'].toString();
        debugPrint('Supabase backup: resolving missing foreign key task_id = $taskIdStr');
        final req = ModelQueries.list(amplify_models.Tasks.classType, where: amplify_models.Tasks.ID.eq(taskIdStr), limit: 10000);
        final res = await Amplify.API.query(request: req).response;
        final items = (res.data?.items ?? []).whereType<amplify_models.Tasks>().toList() ?? [];
        if (items.isNotEmpty) {
          final parentBackedUp = await backupRecord('Tasks', items.first.toJson(), retryCount: retryCount + 1);
          if (parentBackedUp) resolvedAny = true;
        } else {
          debugPrint('Supabase backup: Task $taskIdStr not found in Amplify.');
        }
      }

      // 3. Client
      if (errorBody.contains('clients') || errorBody.contains('client_id') || errorBody.contains('client_name')) {
        dynamic clientIdVal = data['client_id'] ?? data['client_name'];
        if (clientIdVal != null) {
          final clientStr = clientIdVal.toString();
          debugPrint('Supabase backup: resolving missing foreign key client = $clientStr');
          var req = ModelQueries.list(amplify_models.Clients.classType, where: amplify_models.Clients.ID.eq(clientStr), limit: 10000);
          var res = await Amplify.API.query(request: req).response;
          var items = (res.data?.items ?? []).whereType<amplify_models.Clients>().toList() ?? [];
          if (items.isEmpty) {
            req = ModelQueries.list(amplify_models.Clients.classType, where: amplify_models.Clients.NAME.eq(clientStr), limit: 10000);
            res = await Amplify.API.query(request: req).response;
            items = (res.data?.items ?? []).whereType<amplify_models.Clients>().toList() ?? [];
          }
          if (items.isNotEmpty) {
            final parentBackedUp = await backupRecord('Clients', items.first.toJson(), retryCount: retryCount + 1);
            if (parentBackedUp) resolvedAny = true;
          } else {
            debugPrint('Supabase backup: Client $clientStr not found in Amplify.');
          }
        }
      }

      // 4. User
      if (errorBody.contains('users') || errorBody.contains('user_id') || errorBody.contains('assigned_to') || errorBody.contains('responsible_id') || errorBody.contains('created_by')) {
        dynamic missingUserId = data['user_id'] ?? data['assigned_to'] ?? data['responsible_id'] ?? data['created_by'];
        if (missingUserId != null) {
          final userIdStr = missingUserId.toString();
          debugPrint('Supabase backup: resolving missing foreign key user_id = $userIdStr');
          final req = ModelQueries.list(amplify_models.Users.classType, where: amplify_models.Users.ID.eq(userIdStr), limit: 10000);
          final res = await Amplify.API.query(request: req).response;
          final items = (res.data?.items ?? []).whereType<amplify_models.Users>().toList() ?? [];
          if (items.isNotEmpty) {
            final parentBackedUp = await backupRecord('Users', items.first.toJson(), retryCount: retryCount + 1);
            if (parentBackedUp) resolvedAny = true;
          } else {
            debugPrint('Supabase backup: User $userIdStr not found in Amplify.');
          }
        }
      }

      if (resolvedAny) {
        debugPrint('Supabase backup: resolved parent record(s). Retrying backup for $modelName...');
        return await backupRecord(modelName, data, retryCount: retryCount + 1);
      }
    } catch (e) {
      debugPrint('Supabase backup: error during foreign key resolution: $e');
    }
    return false;
  }

  /// Delete a record from Supabase backup.
  Future<bool> deleteRecord(String modelName, dynamic id) async {
    final table = _tableMap[modelName];
    if (table == null) return false;

    // Only Deals uses text/UUID primary keys in Supabase; other tables use integer IDs
    if (modelName != 'Deals' && int.tryParse(id.toString()) == null) {
      return true; // Skip gracefully
    }

    try {
      final response = await http.delete(
        Uri.parse('$_supabaseUrl/rest/v1/$table?id=eq.${Uri.encodeComponent(id.toString())}'),
        headers: _headers,
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      debugPrint('Supabase delete backup error: $e');
      return false;
    }
  }

  /// Delete a user from Supabase by ID, username, or email.
  Future<bool> deleteUser({dynamic id, String? username, String? email}) async {
    try {
      bool deleted = false;
      if (id != null && int.tryParse(id.toString()) != null) {
        final res = await http.delete(
          Uri.parse('$_supabaseUrl/rest/v1/users?id=eq.$id'),
          headers: _headers,
        );
        if (res.statusCode >= 200 && res.statusCode < 300) deleted = true;
      }
      if (username != null && username.isNotEmpty) {
        final res = await http.delete(
          Uri.parse('$_supabaseUrl/rest/v1/users?username=eq.$username'),
          headers: _headers,
        );
        if (res.statusCode >= 200 && res.statusCode < 300) deleted = true;
      }
      if (email != null && email.isNotEmpty) {
        final res = await http.delete(
          Uri.parse('$_supabaseUrl/rest/v1/users?email=eq.$email'),
          headers: _headers,
        );
        if (res.statusCode >= 200 && res.statusCode < 300) deleted = true;
      }

      // If hard delete is blocked by foreign keys in Supabase, soft delete by setting role = 'deleted'
      final patchBody = json.encode({'role': 'deleted'});
      if (id != null && int.tryParse(id.toString()) != null) {
        await http.patch(
          Uri.parse('$_supabaseUrl/rest/v1/users?id=eq.$id'),
          headers: _headers,
          body: patchBody,
        );
      }
      if (username != null && username.isNotEmpty) {
        await http.patch(
          Uri.parse('$_supabaseUrl/rest/v1/users?username=eq.$username'),
          headers: _headers,
          body: patchBody,
        );
      }
      if (email != null && email.isNotEmpty) {
        await http.patch(
          Uri.parse('$_supabaseUrl/rest/v1/users?email=eq.$email'),
          headers: _headers,
          body: patchBody,
        );
      }

      return deleted;
    } catch (e) {
      debugPrint('Supabase deleteUser error: $e');
      return false;
    }
  }

  /// Check if Supabase is reachable.
  Future<bool> isAvailable() async {
    try {
      final response = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/users?select=id&limit=1'),
        headers: {'apikey': _supabaseKey, 'Authorization': 'Bearer $_supabaseKey'},
      ).timeout(const Duration(seconds: 5));
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Imports missing billings from Supabase to Amplify.
  Future<void> importMissingBillings() async {
    try {
      final response = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/billings?select=*'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final List<dynamic> sbBillings = json.decode(response.body);
        
        // Fetch existing Amplify billings
        var req = ModelQueries.list(amplify_models.Billings.classType, limit: 10000);
        var res = await Amplify.API.query(request: req).response;
        final existingMap = {
          for (var b in (res.data?.items ?? []).whereType<amplify_models.Billings>())
            b.id: b
        };
        
        int importedCount = 0;
        int updatedCount = 0;
        for (var sbData in sbBillings) {
          final String sbId = sbData['id'].toString();
          final existing = existingMap[sbId];
          if (existing == null) {
            final newBilling = amplify_models.Billings(
              id: sbId,
              client_name: sbData['client_name']?.toString(),
              invoice_no: sbData['invoice_no']?.toString(),
              date: sbData['date']?.toString(),
              amount: sbData['amount']?.toString(),
              type: sbData['type']?.toString(),
              category: sbData['category']?.toString(),
              authorities: sbData['authorities']?.toString(),
              status: sbData['status']?.toString(),
              created_at: sbData['created_at']?.toString(),
              data: sbData['data'] != null ? (sbData['data'] is String ? sbData['data'] : jsonEncode(sbData['data'])) : null,
            );
            final mutReq = ModelMutations.create(newBilling);
            await Amplify.API.mutate(request: mutReq).response;
            importedCount++;
          } else {
            final sbAuth = sbData['authorities']?.toString();
            if (sbAuth != null && sbAuth.isNotEmpty && sbAuth != existing.authorities) {
              final updatedBilling = existing.copyWith(
                authorities: sbAuth,
              );
              final mutReq = ModelMutations.update(updatedBilling);
              await Amplify.API.mutate(request: mutReq).response;
              updatedCount++;
            }
          }
        }
        debugPrint('Successfully imported $importedCount missing, synced $updatedCount updated billings from Supabase.');
      } else {
        debugPrint('Supabase import failed: ${response.statusCode} ${response.body}');
      }
    } catch (e) {
      debugPrint('Supabase import error: $e');
    }
  }

  /// Imports missing clients from Supabase to Amplify.
  Future<void> importMissingClients() async {
    try {
      final response = await http.get(Uri.parse('$_supabaseUrl/rest/v1/clients?select=*'), headers: _headers);
      if (response.statusCode == 200) {
        final List<dynamic> sbClients = json.decode(response.body);
        var req = ModelQueries.list(amplify_models.Clients.classType, limit: 10000);
        var res = await Amplify.API.query(request: req).response;
        final existingMap = { for (var item in (res.data?.items ?? [])) item!.id: item };
        int importedCount = 0;
        int updatedCount = 0;
        for (var sbData in sbClients) {
          final String sbId = sbData['id'].toString();
          
          List<String>? companiesList;
          if (sbData['companies'] != null) {
            try {
              companiesList = List<String>.from(sbData['companies']);
            } catch (_) {}
          }
          
          List<String>? customFieldsList;
          if (sbData['custom_fields'] != null) {
            try {
              customFieldsList = List<String>.from(sbData['custom_fields']);
            } catch (_) {}
          }
          
          final newClient = amplify_models.Clients(
            id: sbId,
            name: sbData['name']?.toString(),
            email: sbData['email']?.toString(),
            phone: sbData['phone']?.toString(),
            address: sbData['address']?.toString(),
            type_of_work: sbData['type_of_work']?.toString(),
            case_number: sbData['case_number']?.toString(),
            dob: sbData['dob']?.toString(),
            file_no: sbData['file_no']?.toString(),
            file_date: sbData['file_date']?.toString(),
            is_contacted: sbData['is_contacted'] == true || sbData['is_contacted'] == 'true',
            managed_by: sbData['managed_by']?.toString(),
            balance_due: sbData['balance_due']?.toString(),
            registration_number: sbData['registration_number']?.toString(),
            bank_account_details: sbData['bank_account_details']?.toString(),
            created_at: sbData['created_at']?.toString(),
            review_rating: sbData['review_rating'] != null ? int.tryParse(sbData['review_rating'].toString()) : null,
            companies: companiesList,
            custom_fields: customFieldsList,
          );
          
          if (!existingMap.containsKey(sbId)) {
            final mutReq = ModelMutations.create(newClient);
            await Amplify.API.mutate(request: mutReq).response;
            importedCount++;
          } else {
            final mutReq = ModelMutations.update(newClient);
            await Amplify.API.mutate(request: mutReq).response;
            updatedCount++;
          }
        }
        debugPrint('Successfully imported $importedCount missing and updated $updatedCount clients from Supabase.');
      }
    } catch (e) {
      debugPrint('Supabase import clients error: $e');
    }
  }

  /// Imports missing deals from Supabase to Amplify.
  Future<void> importMissingDeals() async {
    try {
      final response = await http.get(Uri.parse('$_supabaseUrl/rest/v1/deals?select=*'), headers: _headers);
      if (response.statusCode == 200) {
        final List<dynamic> sbDeals = json.decode(response.body);
        var req = ModelQueries.list(amplify_models.Deals.classType, limit: 10000);
        var res = await Amplify.API.query(request: req).response;
        final existingMap = { for (var item in (res.data?.items ?? [])) item!.id: item };
        int importedCount = 0;
        int updatedCount = 0;
        for (var sbData in sbDeals) {
          final String sbId = sbData['id'].toString();
          final newDeal = amplify_models.Deals(
            id: sbId,
            name: sbData['name']?.toString(),
            client_id: sbData['client_id'] != null ? int.tryParse(sbData['client_id'].toString()) : null,
            client_name: sbData['client_name']?.toString(),
            contact_info: sbData['contact_info']?.toString(),
            company: sbData['company']?.toString(),
            work_type: sbData['work_type']?.toString(),
            stage: sbData['stage']?.toString(),
            responsible_id: sbData['responsible_id'] != null ? int.tryParse(sbData['responsible_id'].toString()) : null,
            responsible_name: sbData['responsible_name']?.toString(),
            amount: sbData['amount'] != null ? double.tryParse(sbData['amount'].toString()) : null,
            currency: sbData['currency']?.toString(),
            pipeline: sbData['pipeline']?.toString(),
            priority: sbData['priority']?.toString(),
            description: sbData['description']?.toString(),
            created_at: sbData['created_at']?.toString(),
            updated_at: sbData['updated_at']?.toString(),
            closed_at: sbData['closed_at']?.toString(),
            is_won: sbData['is_won'] == true || sbData['is_won'] == 'true',
            reg_fee_required: sbData['reg_fee_required']?.toString(),
            files_received: sbData['files_received']?.toString(),
            contact_status: sbData['contact_status']?.toString(),
            files_asked: sbData['files_asked']?.toString(),
            est_amount_work: sbData['est_amount_work'] != null ? double.tryParse(sbData['est_amount_work'].toString()) : null,
            create_invoice_share: sbData['create_invoice_share']?.toString(),
            expense_spent: sbData['expense_spent'] != null ? double.tryParse(sbData['expense_spent'].toString()) : null,
            upload_invoice_path: sbData['upload_invoice_path']?.toString(),
            send_to_customer: sbData['send_to_customer']?.toString(),
            register_no: sbData['register_no']?.toString(),
            invoice_amount: sbData['invoice_amount'] != null ? double.tryParse(sbData['invoice_amount'].toString()) : null,
            payment_type: sbData['payment_type']?.toString(),
            drive_link: sbData['drive_link']?.toString(),
            billing_id: sbData['billing_id'] != null ? int.tryParse(sbData['billing_id'].toString()) : null,
            quotation_id: sbData['quotation_id'] != null ? int.tryParse(sbData['quotation_id'].toString()) : null,
            payment_received: sbData['payment_received'] != null ? double.tryParse(sbData['payment_received'].toString()) : null,
            part_payment_amount: sbData['part_payment_amount'] != null ? double.tryParse(sbData['part_payment_amount'].toString()) : null,
            noc_obtained: sbData['noc_obtained'] == true || sbData['noc_obtained'] == 'true',
            referred_by: sbData['referred_by']?.toString(),
            expenses_list: sbData['expenses_list']?.toString(),
          );
          
          if (!existingMap.containsKey(sbId)) {
            final mutReq = ModelMutations.create(newDeal);
            await Amplify.API.mutate(request: mutReq).response;
            importedCount++;
          } else {
            final mutReq = ModelMutations.update(newDeal);
            await Amplify.API.mutate(request: mutReq).response;
            updatedCount++;
          }
        }
        debugPrint('Successfully imported $importedCount missing and updated $updatedCount deals from Supabase.');
      }
    } catch (e) {
      debugPrint('Supabase import deals error: $e');
    }
  }

  /// Imports missing client documents from Supabase to Amplify.
  Future<void> importMissingDocuments() async {
    try {
      final response = await http.get(Uri.parse('$_supabaseUrl/rest/v1/client_documents?select=*'), headers: _headers);
      if (response.statusCode == 200) {
        final List<dynamic> sbDocs = json.decode(response.body);
        var req = ModelQueries.list(amplify_models.ClientDocuments.classType, limit: 10000);
        var res = await Amplify.API.query(request: req).response;
        final existingIds = (res.data?.items ?? []).map((b) => b?.id).toSet();
        int importedCount = 0;
        for (var sbData in sbDocs) {
          final String sbId = sbData['id'].toString();
          if (!existingIds.contains(sbId)) {
            final newDoc = amplify_models.ClientDocuments(
              id: sbId,
              client_id: sbData['client_id']?.toString(),
              client_name: sbData['client_name']?.toString(),
              document_name: sbData['document_name']?.toString(),
              storage_path: sbData['storage_path']?.toString(),
              og_copy: sbData['og_copy']?.toString(),
              remarks: sbData['remarks']?.toString(),
              created_at: sbData['created_at']?.toString(),
              verification_status: sbData['verification_status']?.toString(),
              rejection_reason: sbData['rejection_reason']?.toString(),
            );
            final mutReq = ModelMutations.create(newDoc);
            await Amplify.API.mutate(request: mutReq).response;
            importedCount++;
          }
        }
        debugPrint('Successfully imported $importedCount missing documents from Supabase.');
      }
    } catch (e) {
      debugPrint('Supabase import docs error: $e');
    }
  }

  Future<Map<String, int>> getUsernameToIdMap() async {
    try {
      final response = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/users?select=id,username,email,name'),
        headers: _headers,
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final List<dynamic> data = json.decode(response.body);
        final map = <String, int>{};
        for (var u in data) {
          final id = u['id'] is int ? u['id'] as int : int.tryParse(u['id']?.toString() ?? '') ?? 0;
          if (id <= 0) continue;
          map[id.toString()] = id;
          if (u['username'] != null) map[u['username'].toString().toLowerCase().trim()] = id;
          if (u['email'] != null) map[u['email'].toString().toLowerCase().trim()] = id;
          if (u['name'] != null) map[u['name'].toString().toLowerCase().trim()] = id;
        }
        return map;
      }
    } catch (e) {
      debugPrint('Supabase getUsernameToIdMap error: $e');
    }
    return {};
  }

  Future<List<Map<String, dynamic>>> getActivityLogs([String? monthPrefix]) async {
    try {
      String url = '$_supabaseUrl/rest/v1/activity_logs?select=*&order=created_at.desc&limit=10000';
      if (monthPrefix != null && monthPrefix.isNotEmpty) {
        url = '$_supabaseUrl/rest/v1/activity_logs?created_at=like.$monthPrefix%25&select=*&order=created_at.desc&limit=10000';
      }
      final response = await http.get(
        Uri.parse(url),
        headers: _headers,
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(json.decode(response.body));
      }
    } catch (e) {
      debugPrint('Supabase getActivityLogs error: $e');
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getBillings() async {
    try {
      final response = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/billings?select=*&order=created_at.desc&limit=10000'),
        headers: _headers,
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(json.decode(response.body));
      }
    } catch (e) {
      debugPrint('Supabase getBillings error: $e');
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getStaffAttendance([String? monthPrefix]) async {
    try {
      String url = '$_supabaseUrl/rest/v1/staff_attendance?select=*&order=id.desc&limit=10000';
      if (monthPrefix != null && monthPrefix.isNotEmpty) {
        url = '$_supabaseUrl/rest/v1/staff_attendance?attendance_date=like.$monthPrefix%25&select=*&order=id.desc&limit=10000';
      }
      final response = await http.get(Uri.parse(url), headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(json.decode(response.body));
      }
    } catch (e) {
      debugPrint('Supabase getStaffAttendance error: $e');
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getUserSessions([String? monthPrefix]) async {
    try {
      String url = '$_supabaseUrl/rest/v1/user_sessions?select=*&order=id.desc&limit=10000';
      if (monthPrefix != null && monthPrefix.isNotEmpty) {
        url = '$_supabaseUrl/rest/v1/user_sessions?login_time=like.$monthPrefix%25&select=*&order=id.desc&limit=10000';
      }
      final response = await http.get(Uri.parse(url), headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(json.decode(response.body));
      }
    } catch (e) {
      debugPrint('Supabase getUserSessions error: $e');
    }
    return [];
  }

  /// Get all users data from Supabase
  Future<List<Map<String, dynamic>>> getAllUsersData() async {
    try {
      final response = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/users?select=id,username,email,name,role'),
        headers: _headers,
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final List<dynamic> data = json.decode(response.body);
        return data.cast<Map<String, dynamic>>();
      }
    } catch (e) {
      debugPrint('Supabase getAllUsersData error: $e');
    }
    return [];
  }

  /// Get complete users data with all fields from Supabase (fallback for restrictive Amplify auth rules)
  Future<List<Map<String, dynamic>>> getFullUsersData() async {
    try {
      final response = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/users?role=neq.deleted'),
        headers: _headers,
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final List<dynamic> data = json.decode(response.body);
        return data
            .cast<Map<String, dynamic>>()
            .where((u) => (u['role'] ?? '').toString().toLowerCase() != 'deleted')
            .toList();
      }
    } catch (e) {
      debugPrint('Supabase getFullUsersData error: $e');
    }
    return [];
  }

  /// Get user ID by username or email
  Future<int?> getUserIdByUsername(String username) async {
    try {
      final clean = username.trim().toLowerCase();
      final map = await getUsernameToIdMap();
      if (map.containsKey(clean)) return map[clean];
      final userPart = clean.contains('@') ? clean.split('@')[0] : clean;
      if (map.containsKey(userPart)) return map[userPart];

      final response = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/users?or=(username.ilike.$userPart,email.ilike.$clean)&select=id'),
        headers: _headers,
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final List<dynamic> data = json.decode(response.body);
        if (data.isNotEmpty) {
          return data.first['id'] as int;
        }
      }
    } catch (e) {
      debugPrint('Supabase getUserId error: $e');
    }
    return null;
  }

  String _encodeStoragePath(String path) {
    final clean = path.startsWith('/') ? path.substring(1) : path;
    return clean.split('/').map(Uri.encodeComponent).join('/');
  }

  bool _isBucketMissingResponse(int statusCode, String body) {
    if (statusCode != 400 && statusCode != 404) return false;
    final lower = body.toLowerCase();
    return lower.contains('nosuchbucket') || lower.contains('bucket not found');
  }

  /// Checks whether the Supabase Storage bucket exists before syncing/uploading.
  Future<bool> isStorageBucketAvailable() async {
    try {
      final probeUrl = '$_supabaseUrl/storage/v1/object/info/$_storageBucket/__bucket_probe__';
      final res = await http.get(Uri.parse(probeUrl), headers: _headers).timeout(const Duration(seconds: 10));
      if (_isBucketMissingResponse(res.statusCode, res.body)) {
        _bucketUnavailableUntil = DateTime.now().add(const Duration(minutes: 5));
        return false;
      }
      _bucketUnavailableUntil = null;
      return true;
    } catch (e) {
      debugPrint('Supabase bucket probe error: $e');
      return false;
    }
  }

  /// Backup a file to Supabase Storage.
  Future<bool> backupFile(String key, Uint8List bytes) async {
    if (_bucketUnavailableUntil != null && DateTime.now().isBefore(_bucketUnavailableUntil!)) {
      return false;
    }

    try {
      final encodedKey = _encodeStoragePath(key);
      final url = '$_supabaseUrl/storage/v1/object/$_storageBucket/$encodedKey';
      final response = await http.post(
        Uri.parse(url),
        headers: {
          'apikey': _supabaseKey,
          'Authorization': 'Bearer $_supabaseKey',
          'Content-Type': 'application/octet-stream',
          'x-upsert': 'true',
        },
        body: bytes,
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        _bucketUnavailableUntil = null;
        debugPrint('Supabase backup: Uploaded file $key');
        return true;
      }

      if (_isBucketMissingResponse(response.statusCode, response.body)) {
        _bucketUnavailableUntil = DateTime.now().add(const Duration(minutes: 5));
        debugPrint(
          'Supabase backup skipped: Storage bucket "$_storageBucket" does not exist in Supabase. '
          'Create a public bucket named "$_storageBucket" in Supabase Dashboard -> Storage.',
        );
        return false;
      }

      debugPrint('Supabase backup file failed: ${response.statusCode} - ${response.body}');
      return false;
    } catch (e) {
      debugPrint('Supabase backup file error: $e');
      return false;
    }
  }

  /// Fire-and-forget file backup.
  void backupFileInBackground(String key, Uint8List bytes) {
    Future.microtask(() async {
      await backupFile(key, bytes);
    });
  }

  /// Sync missing files from S3 to Supabase Storage.
  Future<Map<String, dynamic>> syncMissingFiles() async {
    if (_isSyncingFiles) {
      debugPrint('S3 to Supabase file sync is already in progress. Ignoring duplicate call.');
      return {
        'ok': false,
        'alreadyRunning': true,
        'synced': 0,
        'skipped': 0,
        'failed': 0,
        'error': 'File sync is already running.',
      };
    }

    _isSyncingFiles = true;
    int syncedCount = 0;
    int skippedCount = 0;
    int failedCount = 0;

    try {
      // Force fresh bucket probe before touching S3
      _bucketUnavailableUntil = null;
      final bucketAvailable = await isStorageBucketAvailable();
      if (!bucketAvailable) {
        const msg =
            'Supabase Storage bucket "$_storageBucket" not found (NoSuchBucket). '
            'Please create a public bucket named "$_storageBucket" in Supabase Dashboard -> Storage before syncing.';
        debugPrint(msg);
        return {
          'ok': false,
          'synced': 0,
          'skipped': 0,
          'failed': 0,
          'error': msg,
        };
      }

      debugPrint('Starting S3 to Supabase file sync...');
      final result = await Amplify.Storage.list(
        path: const StoragePath.fromString('public/'),
        options: const StorageListOptions(
          pluginOptions: S3ListPluginOptions.listAll(),
        ),
      ).result;

      final seenPaths = <String>{};
      for (final item in result.items) {
        final path = item.path;
        if (path.endsWith('/') ||
            path.endsWith('.emptyPlaceholder') ||
            path.endsWith('.keep') ||
            !seenPaths.add(path)) {
          continue;
        }

        // Check if file already exists in Supabase
        final encodedPath = _encodeStoragePath(path);
        final checkUrl = '$_supabaseUrl/storage/v1/object/info/$_storageBucket/$encodedPath';
        final checkRes = await http.get(Uri.parse(checkUrl), headers: _headers).timeout(const Duration(seconds: 15));

        if (checkRes.statusCode == 200) {
          skippedCount++;
          continue; // File exists
        }

        if (_isBucketMissingResponse(checkRes.statusCode, checkRes.body)) {
          _bucketUnavailableUntil = DateTime.now().add(const Duration(minutes: 5));
          const msg = 'Sync aborted: Supabase Storage bucket "$_storageBucket" not found.';
          debugPrint(msg);
          return {
            'ok': false,
            'synced': syncedCount,
            'skipped': skippedCount,
            'failed': failedCount,
            'error': msg,
          };
        }

        // Doesn't exist in Supabase; download from S3 and upload
        debugPrint('Downloading missing file from S3: $path');
        try {
          final downloadResult = await Amplify.Storage.downloadData(
            path: StoragePath.fromString(path),
          ).result;

          final bytes = Uint8List.fromList(downloadResult.bytes);
          final success = await backupFile(path, bytes);
          if (success) {
            syncedCount++;
          } else {
            failedCount++;
            if (_bucketUnavailableUntil != null) {
              return {
                'ok': false,
                'synced': syncedCount,
                'skipped': skippedCount,
                'failed': failedCount,
                'error': 'Sync aborted: Supabase Storage bucket "$_storageBucket" is unavailable.',
              };
            }
          }
        } catch (fileErr) {
          failedCount++;
          debugPrint('Error syncing file $path: $fileErr');
        }
      }

      debugPrint('Finished file sync. Uploaded $syncedCount missing files (skipped $skippedCount, failed $failedCount).');
      return {
        'ok': true,
        'synced': syncedCount,
        'skipped': skippedCount,
        'failed': failedCount,
      };
    } catch (e) {
      debugPrint('Error syncing missing files: $e');
      return {
        'ok': false,
        'synced': syncedCount,
        'skipped': skippedCount,
        'failed': failedCount,
        'error': e.toString(),
      };
    } finally {
      _isSyncingFiles = false;
    }
  }
}
