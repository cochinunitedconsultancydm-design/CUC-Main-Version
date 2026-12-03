import 'package:amplify_api/amplify_api.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:flutter/foundation.dart';
import 'supabase_backup_service.dart';

/// Wrapper around Amplify API that automatically backs up mutations to Supabase.
/// Use this instead of calling Amplify.API.mutate() directly for critical data.
class BackupAwareApi {
  static final BackupAwareApi _instance = BackupAwareApi._();
  factory BackupAwareApi() => _instance;
  BackupAwareApi._();

  final _backup = SupabaseBackupService();

  Future<GraphQLResponse<T>> create<T extends Model>(T model, {APIAuthorizationType? authorizationMode}) async {
    final response = await Amplify.API
        .mutate(request: ModelMutations.create(model, authorizationMode: authorizationMode))
        .response;

    if (response.hasErrors) {
      debugPrint('GraphQL mutation errors: ${response.errors}');
      throw Exception(response.errors.map((e) => e.message).join(', '));
    }

    if (response.data != null) {
      _backupInBackground(model.getInstanceType().modelName(), model.toJson());
    }
    return response;
  }

  /// Update a record in DynamoDB and backup to Supabase.
  Future<GraphQLResponse<T>> update<T extends Model>(T model, {APIAuthorizationType? authorizationMode}) async {
    final response = await Amplify.API
        .mutate(request: ModelMutations.update(model, authorizationMode: authorizationMode))
        .response;

    if (response.hasErrors) {
      debugPrint('GraphQL mutation errors: ${response.errors}');
      throw Exception(response.errors.map((e) => e.message).join(', '));
    }

    if (response.data != null) {
      _backupInBackground(model.getInstanceType().modelName(), model.toJson());
    }
    return response;
  }

  /// Delete a record from DynamoDB and Supabase.
  Future<GraphQLResponse<T>> delete<T extends Model>(T model, {APIAuthorizationType? authorizationMode}) async {
    final response = await Amplify.API
        .mutate(request: ModelMutations.delete(model, authorizationMode: authorizationMode))
        .response;

    if (response.hasErrors) {
      final isAuthMutationError = response.errors.any(
        (e) => e.message.contains('Not Authorized') || e.message.contains('Unauthorized'),
      );
      if (!isAuthMutationError) {
        debugPrint('GraphQL delete errors: ${response.errors}');
        throw Exception(response.errors.map((e) => e.message).join(', '));
      }
      // Do not delete from Supabase backup if DynamoDB rejected the delete
      return response;
    }

    String modelId = '';
    try {
      modelId = (model as dynamic).id.toString();
    } catch (e) {
      try {
        modelId = (model as dynamic).getId().toString();
      } catch (_) {}
    }
    if (modelId.isNotEmpty) {
      _deleteBackupInBackground(
          model.getInstanceType().modelName(), modelId);
    }
    return response;
  }

  /// Delete a record by ID from DynamoDB and Supabase.
  Future<GraphQLResponse<T>> deleteById<T extends Model>(ModelType<T> classType, ModelIdentifier<T> id, {APIAuthorizationType? authorizationMode}) async {
    final response = await Amplify.API
        .mutate(request: ModelMutations.deleteById(classType, id, authorizationMode: authorizationMode))
        .response;

    if (response.hasErrors) {
      final isAuthMutationError = response.errors.any(
        (e) => e.message.contains('Not Authorized') || e.message.contains('Unauthorized'),
      );
      if (!isAuthMutationError) {
        debugPrint('GraphQL deleteById errors: ${response.errors}');
        throw Exception(response.errors.map((e) => e.message).join(', '));
      }
      return response;
    }

    if (response.data != null) {
      _deleteBackupInBackground(
          classType.modelName(), id.serializeAsString());
    }
    return response;
  }

  /// Fire-and-forget backup to Supabase (non-blocking).
  void _backupInBackground(String modelName, Map<String, dynamic> data) {
    Future.microtask(() async {
      try {
        final success = await _backup.backupRecord(modelName, data);
        if (!success) {
          debugPrint('Supabase backup queued retry for $modelName');
        }
      } catch (e) {
        debugPrint('Supabase backup error: $e');
      }
    });
  }

  void _deleteBackupInBackground(String modelName, String id) {
    Future.microtask(() async {
      try {
        await _backup.deleteRecord(modelName, id);
      } catch (e) {
        debugPrint('Supabase delete backup error: $e');
      }
    });
  }
}
