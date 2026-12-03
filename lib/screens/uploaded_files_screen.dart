import 'package:amplify_api/amplify_api.dart';
import 'package:flutter/material.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:intl/intl.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../models/client_document.dart';
import '../models/ModelProvider.dart';
import '../theme.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:amplify_storage_s3/amplify_storage_s3.dart';
import 'package:cuc_app/services/backup_aware_api.dart';
import 'package:cuc_app/services/supabase_backup_service.dart';
import '../services/auth_service.dart';

class UploadedFilesScreen extends StatefulWidget {
  const UploadedFilesScreen({super.key});

  @override
  State<UploadedFilesScreen> createState() => _UploadedFilesScreenState();
}

class _UploadedFilesScreenState extends State<UploadedFilesScreen> {
  List<ClientDocument> _documents = [];
  Map<String, String> _documentUploaders = {};
  bool _isLoading = true;
  bool _isAdmin = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _checkAdminRole();
    _fetchDocuments();
  }

  Future<void> _checkAdminRole() async {
    final isAdmin = await AuthService().isAdmin();
    if (mounted) setState(() => _isAdmin = isAdmin);
  }

  Future<void> _fetchDocuments() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final req = ModelQueries.list(ClientDocuments.classType, limit: 10000);
      final res = await Amplify.API.query(request: req).response;
      var all = (res.data?.items ?? []).whereType<ClientDocuments>().toList() ?? [];
      
      all.sort((a, b) {
        final dateA = a.createdAt?.getDateTimeInUtc() ?? DateTime(2000);
        final dateB = b.createdAt?.getDateTimeInUtc() ?? DateTime(2000);
        return dateB.compareTo(dateA);
      });

      if (mounted) {
        setState(() {
          _documents = all.map((m) => ClientDocument.fromMap({
            'id': m.id,
            'client_id': m.client_id,
            'client_name': m.client_name,
            'document_name': m.document_name,
            'storage_path': m.storage_path,
            'og_copy': m.og_copy,
            'remarks': m.remarks,
            'verification_status': m.verification_status,
            'rejection_reason': m.rejection_reason,
            'created_at': m.createdAt?.getDateTimeInUtc().toIso8601String(),
          })).toList();
          _isLoading = false;
        });
      }

      // Fetch logs and uploaders
      try {
        final logsReq = ModelQueries.list(ActivityLogs.classType, where: ActivityLogs.ACTION.eq('FILE_UPLOADED'), limit: 10000);
        final logsRes = await Amplify.API.query(request: logsReq).response;
        final logs = (logsRes.data?.items ?? []).whereType<ActivityLogs>().toList();
        
        final userMap = await SupabaseBackupService().getUsernameToIdMap();
        final idToNameMap = {for (var e in userMap.entries) e.value: e.key}; // Reverse map for quick lookup
        
        final uploaders = <String, String>{};
        for (var log in logs) {
          if (log.details != null && log.user_id != null) {
            final docNameMatch = RegExp(r'Uploaded (?:document|file):\s*(.*?)(?:\s+for client|$)').firstMatch(log.details!);
            if (docNameMatch != null) {
               final docName = docNameMatch.group(1)?.trim();
               if (docName != null) {
                 uploaders[docName] = idToNameMap[log.user_id] ?? 'System';
               }
            }
          }
        }
        
        if (mounted) {
          setState(() {
            _documentUploaders = uploaders;
          });
        }
      } catch (e) {
        debugPrint('Error fetching logs for uploaders: $e');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Failed to load documents: $e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _updateField(String id, String field, String value) async {
    try {
      final req = ModelQueries.list(ClientDocuments.classType, where: ClientDocuments.ID.eq(id), limit: 10000);
      final res = await Amplify.API.query(request: req).response;
      if (res.data?.items.isNotEmpty == true) {
        final doc = res.data!.items.first!;
        var updated = doc;
        if (field == 'og_copy') {
          updated = doc.copyWith(og_copy: value);
        } else if (field == 'remarks') {
          updated = doc.copyWith(remarks: value);
        } else if (field == 'verification_status') {
          updated = doc.copyWith(verification_status: value);
        } else if (field == 'rejection_reason') {
          updated = doc.copyWith(rejection_reason: value);
        }
        await BackupAwareApi().update(updated);
      }
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Updated successfully'), backgroundColor: Colors.green, duration: Duration(seconds: 1)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _downloadFile(ClientDocument doc) async {
    try {
      final result = await Amplify.Storage.getUrl(
        path: StoragePath.fromString(doc.storagePath),
        options: const StorageGetUrlOptions(
          pluginOptions: S3GetUrlPluginOptions(
            validateObjectExistence: true,
            expiresIn: Duration(hours: 1),
          ),
        ),
      ).result;
      
      final url = result.url.toString();
      if (await canLaunchUrl(Uri.parse(url))) {
        await launchUrl(Uri.parse(url));
      } else {
        throw Exception("Could not open file URL");
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open file: $e'), backgroundColor: Colors.redAccent));
    }
  }

  Future<void> _deleteDocument(ClientDocument doc) async {
    if (!_isAdmin) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Permission Denied: Only Admin can delete records'), backgroundColor: Colors.red),
        );
      }
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Record'),
        content: Text('Delete record for "${doc.documentName}"? Note: This does not delete the actual file from storage.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      )
    );

    if (confirm == true) {
      try {
        final req = ModelQueries.list(ClientDocuments.classType, where: ClientDocuments.ID.eq(doc.id), limit: 10000);
        final res = await Amplify.API.query(request: req).response;
        if (res.data?.items.isNotEmpty == true) {
          await BackupAwareApi().delete(res.data!.items.first!);
        }
        _fetchDocuments();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Delete failed: $e'), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _approveDocument(ClientDocument doc) async {
    setState(() {
      final index = _documents.indexWhere((d) => d.id == doc.id);
      if (index != -1) {
        _documents[index] = ClientDocument(
          id: doc.id, clientId: doc.clientId, clientName: doc.clientName,
          documentName: doc.documentName, storagePath: doc.storagePath,
          ogCopy: doc.ogCopy, remarks: doc.remarks, createdAt: doc.createdAt,
          verificationStatus: 'File OK', rejectionReason: ''
        );
      }
    });
    await _updateField(doc.id, 'verification_status', 'File OK');
    await _updateField(doc.id, 'rejection_reason', '');
  }

  Future<void> _rejectDocument(ClientDocument doc) async {
    final reasonController = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reject Document'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Please provide a reason for rejecting this document:'),
            const SizedBox(height: 16),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(
                hintText: 'e.g. Blurry image, wrong document type...',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              if (reasonController.text.trim().isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a reason')));
                return;
              }
              Navigator.pop(context, true);
            },
            child: const Text('Reject', style: TextStyle(color: Colors.white)),
          ),
        ],
      )
    );

    if (confirm == true) {
      final reason = reasonController.text.trim();
      setState(() {
        final index = _documents.indexWhere((d) => d.id == doc.id);
        if (index != -1) {
          _documents[index] = ClientDocument(
            id: doc.id, clientId: doc.clientId, clientName: doc.clientName,
            documentName: doc.documentName, storagePath: doc.storagePath,
            ogCopy: doc.ogCopy, remarks: doc.remarks, createdAt: doc.createdAt,
            verificationStatus: 'Rejected', rejectionReason: reason
          );
        }
      });
      await _updateField(doc.id, 'verification_status', 'Rejected');
      await _updateField(doc.id, 'rejection_reason', reason);
    }
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(color: AppTheme.primaryColor.withValues(alpha: 0.1), shape: BoxShape.circle),
            child: const Icon(Icons.folder_open_rounded, size: 64, color: AppTheme.primaryColor),
          ),
          const SizedBox(height: 24),
          const Text("No Documents Yet", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textColor)),
          const SizedBox(height: 8),
          Text("Uploaded client files will appear here securely.", style: TextStyle(color: Colors.grey.shade500)),
        ],
      ).animate().fadeIn().slideY(begin: 0.1),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: Colors.red.shade50,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.red.shade100),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 48, color: Colors.red.shade400),
            const SizedBox(height: 16),
            Text('Error Loading Data', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.red.shade800)),
            const SizedBox(height: 8),
            Text(_errorMessage ?? 'Unknown error', textAlign: TextAlign.center, style: TextStyle(color: Colors.red.shade600)),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _fetchDocuments,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade600, foregroundColor: Colors.white),
            ),
          ],
        ),
      ).animate().fadeIn().scaleXY(begin: 0.95),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Premium Header
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 10, offset: const Offset(0, 4)),
              ],
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.folder_shared_rounded, color: AppTheme.primaryColor, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Client Document Vault',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.5),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Manage, track, and verify uploaded client files',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 13, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _fetchDocuments,
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: const Text('Refresh Vault'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ).animate().fadeIn().slideY(begin: -0.1),
          const SizedBox(height: 24),
          
          // Main Content Area
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey.shade200),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 20, offset: const Offset(0, 10)),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _errorMessage != null
                        ? _buildErrorState()
                        : _documents.isEmpty
                            ? _buildEmptyState()
                            : _buildResponsiveContent(),
              ),
            ).animate().fadeIn(delay: 100.ms),
          ),
        ],
      ),
    );
  }

  Widget _buildResponsiveContent() {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 850) {
          return _buildMobileListView();
        }
        return _buildDataTable();
      },
    );
  }

  Widget _buildMobileListView() {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _documents.length,
      separatorBuilder: (context, index) => const SizedBox(height: 16),
      itemBuilder: (context, index) {
        final doc = _documents[index];
        final isNotOk = doc.remarks.toLowerCase().contains('not ok');
        
        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey.shade200),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 10, offset: const Offset(0, 4)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: Client Info and Date
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                  border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: AppTheme.primaryColor.withValues(alpha: 0.1),
                          child: Text(doc.clientName[0].toUpperCase(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.primaryColor)),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(doc.clientName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            Text(DateFormat('dd MMM yyyy, hh:mm a').format(doc.createdAt), style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                          ],
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: doc.verificationStatus == 'File OK' ? Colors.green.shade50 : (doc.verificationStatus == 'Rejected' ? Colors.red.shade50 : Colors.amber.shade50),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: doc.verificationStatus == 'File OK' ? Colors.green.shade200 : (doc.verificationStatus == 'Rejected' ? Colors.red.shade200 : Colors.amber.shade200)),
                      ),
                      child: Text(
                        doc.verificationStatus,
                        style: TextStyle(
                          fontSize: 12, 
                          fontWeight: FontWeight.w700, 
                          color: doc.verificationStatus == 'File OK' ? Colors.green.shade700 : (doc.verificationStatus == 'Rejected' ? Colors.red.shade700 : Colors.amber.shade700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              
              // Body: File info and inputs
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      onTap: () => _downloadFile(doc),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.blue.shade100),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              doc.documentName.toLowerCase().endsWith('.pdf') ? Icons.picture_as_pdf_rounded : Icons.image_rounded,
                              size: 24,
                              color: doc.documentName.toLowerCase().endsWith('.pdf') ? Colors.redAccent : Colors.purpleAccent,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                doc.documentName,
                                style: const TextStyle(color: Colors.blue, fontWeight: FontWeight.bold, fontSize: 15),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Icon(Icons.download_rounded, color: Colors.blue, size: 20),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    
                    Row(
                      children: [
                        const Text('Type:', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey)),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          decoration: BoxDecoration(
                            color: doc.ogCopy == 'Original' ? Colors.purple.shade50 : Colors.blueGrey.shade50,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: doc.ogCopy == 'Original' ? Colors.purple.shade200 : Colors.blueGrey.shade200),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: ['Original', 'Copy', 'NA'].contains(doc.ogCopy) ? doc.ogCopy : 'Copy',
                              icon: Icon(Icons.expand_more_rounded, size: 16, color: doc.ogCopy == 'Original' ? Colors.purple.shade700 : Colors.blueGrey.shade700),
                              isDense: true,
                              style: TextStyle(
                                fontSize: 13, 
                                fontWeight: FontWeight.w700, 
                                color: doc.ogCopy == 'Original' ? Colors.purple.shade700 : Colors.blueGrey.shade700,
                              ),
                              items: const [
                                DropdownMenuItem(value: 'Original', child: Text('Original')),
                                DropdownMenuItem(value: 'Copy', child: Text('Copy')),
                                DropdownMenuItem(value: 'NA', child: Text('NA')),
                              ],
                              onChanged: (val) {
                                if (val != null && val != doc.ogCopy) {
                                  setState(() {
                                    _documents[index] = ClientDocument(
                                      id: doc.id, clientId: doc.clientId, clientName: doc.clientName,
                                      documentName: doc.documentName, storagePath: doc.storagePath,
                                      ogCopy: val, remarks: doc.remarks, createdAt: doc.createdAt,
                                      verificationStatus: doc.verificationStatus, rejectionReason: doc.rejectionReason
                                    );
                                  });
                                  _updateField(doc.id, 'og_copy', val);
                                }
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    
                    const Text('Remarks:', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey)),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: isNotOk ? Colors.red.shade50 : Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isNotOk ? Colors.red.shade200 : Colors.blue.shade200),
                      ),
                      child: TextFormField(
                        initialValue: doc.remarks,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: isNotOk ? Colors.red.shade900 : Colors.blue.shade900,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          hintText: 'Add remarks...',
                          hintStyle: TextStyle(color: isNotOk ? Colors.red.shade300 : Colors.blue.shade300),
                        ),
                        onFieldSubmitted: (val) {
                          if (val != doc.remarks) {
                            _updateField(doc.id, 'remarks', val);
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Visible to Client:', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey)),
                        Switch(
                          value: doc.remarks.contains('[SHARED]'),
                          onChanged: (val) {
                            String newRemarks = doc.remarks.replaceAll('[SHARED]', '').trim();
                            if (val) newRemarks += '${newRemarks.isEmpty ? '' : ' '}[SHARED]';
                            
                            setState(() {
                              _documents[index] = ClientDocument(
                                id: doc.id, clientId: doc.clientId, clientName: doc.clientName,
                                documentName: doc.documentName, storagePath: doc.storagePath,
                                ogCopy: doc.ogCopy, remarks: newRemarks, createdAt: doc.createdAt,
                                verificationStatus: doc.verificationStatus, rejectionReason: doc.rejectionReason
                              );
                            });
                            _updateField(doc.id, 'remarks', newRemarks);
                          },
                          activeThumbColor: AppTheme.primaryColor,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              
              // Footer: Actions
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: Colors.grey.shade100)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (doc.verificationStatus == 'Under Verification') ...[
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _approveDocument(doc),
                          icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                          label: const Text('Approve'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green.shade50,
                            foregroundColor: Colors.green.shade700,
                            elevation: 0,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _rejectDocument(doc),
                          icon: const Icon(Icons.cancel_outlined, size: 18),
                          label: const Text('Reject'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.shade50,
                            foregroundColor: Colors.red.shade700,
                            elevation: 0,
                          ),
                        ),
                      ),
                    ] else if (_isAdmin) ...[
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _deleteDocument(doc),
                          icon: const Icon(Icons.delete_sweep_rounded, size: 18, color: Colors.redAccent),
                          label: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: Colors.red.shade200),
                          ),
                        ),
                      ),
                    ]
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDataTable() {
    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: MediaQuery.of(context).size.width - 64),
          child: DataTable(
            headingRowHeight: 56,
            dataRowMinHeight: 64,
            dataRowMaxHeight: 64,
            headingRowColor: WidgetStateProperty.resolveWith((states) => const Color(0xFFF8FAFC)),
            horizontalMargin: 24,
            dividerThickness: 1,
            columns: const [
              DataColumn(label: Text('#', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Upload Date', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Client Info', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Document', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Type', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Verification Status', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Uploaded By', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Remarks', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Client Visible', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
              DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey))),
            ],
            rows: List.generate(_documents.length, (index) {
              final doc = _documents[index];
              final isNotOk = doc.remarks.toLowerCase().contains('not ok');
              
              return DataRow(
                color: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.hovered)) return Colors.grey.shade50;
                  return index.isEven ? Colors.white : const Color(0xFFFAFAFA);
                }),
                cells: [
                  DataCell(Text('${index + 1}', style: TextStyle(color: Colors.grey.shade600, fontWeight: FontWeight.w600))),
                  DataCell(
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(DateFormat('dd MMM yyyy').format(doc.createdAt), style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(DateFormat('hh:mm a').format(doc.createdAt), style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
                      ],
                    )
                  ),
                  DataCell(
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 14,
                          backgroundColor: AppTheme.primaryColor.withValues(alpha: 0.1),
                          child: Text(doc.clientName[0].toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primaryColor)),
                        ),
                        const SizedBox(width: 12),
                        Text(doc.clientName, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ],
                    )
                  ),
                  DataCell(
                    InkWell(
                      onTap: () => _downloadFile(doc),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              doc.documentName.toLowerCase().endsWith('.pdf') ? Icons.picture_as_pdf_rounded : Icons.image_rounded,
                              size: 16,
                              color: doc.documentName.toLowerCase().endsWith('.pdf') ? Colors.redAccent : Colors.purpleAccent,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                doc.documentName,
                                style: const TextStyle(color: Colors.blue, fontWeight: FontWeight.w500),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  ),
                  DataCell(
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: doc.ogCopy == 'Original' ? Colors.purple.shade50 : Colors.blueGrey.shade50,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: doc.ogCopy == 'Original' ? Colors.purple.shade200 : Colors.blueGrey.shade200),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: ['Original', 'Copy', 'NA'].contains(doc.ogCopy) ? doc.ogCopy : 'Copy',
                          icon: Icon(Icons.expand_more_rounded, size: 16, color: doc.ogCopy == 'Original' ? Colors.purple.shade700 : Colors.blueGrey.shade700),
                          isDense: true,
                          style: TextStyle(
                            fontSize: 12, 
                            fontWeight: FontWeight.w700, 
                            color: doc.ogCopy == 'Original' ? Colors.purple.shade700 : Colors.blueGrey.shade700,
                          ),
                          items: const [
                            DropdownMenuItem(value: 'Original', child: Text('Original')),
                            DropdownMenuItem(value: 'Copy', child: Text('Copy')),
                            DropdownMenuItem(value: 'NA', child: Text('NA')),
                          ],
                          onChanged: (val) {
                            if (val != null && val != doc.ogCopy) {
                              setState(() {
                                _documents[index] = ClientDocument(
                                  id: doc.id, clientId: doc.clientId, clientName: doc.clientName,
                                  documentName: doc.documentName, storagePath: doc.storagePath,
                                  ogCopy: val, remarks: doc.remarks, createdAt: doc.createdAt,
                                  verificationStatus: doc.verificationStatus, rejectionReason: doc.rejectionReason
                                );
                              });
                              _updateField(doc.id, 'og_copy', val);
                            }
                          },
                        ),
                      ),
                    )
                  ),
                  DataCell(
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: doc.verificationStatus == 'File OK' ? Colors.green.shade50 : (doc.verificationStatus == 'Rejected' ? Colors.red.shade50 : Colors.amber.shade50),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: doc.verificationStatus == 'File OK' ? Colors.green.shade200 : (doc.verificationStatus == 'Rejected' ? Colors.red.shade200 : Colors.amber.shade200)),
                      ),
                      child: Text(
                        doc.verificationStatus,
                        style: TextStyle(
                          fontSize: 12, 
                          fontWeight: FontWeight.w700, 
                          color: doc.verificationStatus == 'File OK' ? Colors.green.shade700 : (doc.verificationStatus == 'Rejected' ? Colors.red.shade700 : Colors.amber.shade700),
                        ),
                      ),
                    )
                  ),
                  DataCell(
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _documentUploaders[doc.documentName] ?? 'Unknown',
                        style: const TextStyle(fontWeight: FontWeight.w500, color: Colors.blue, fontSize: 12),
                      ),
                    )
                  ),
                  DataCell(
                    Container(
                      width: 200,
                      decoration: BoxDecoration(
                        color: isNotOk ? Colors.red.shade50 : Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: isNotOk ? Colors.red.shade200 : Colors.blue.shade200),
                      ),
                      child: TextFormField(
                        initialValue: doc.remarks,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isNotOk ? Colors.red.shade900 : Colors.blue.shade900,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          hintText: 'Add remarks...',
                          hintStyle: TextStyle(color: isNotOk ? Colors.red.shade300 : Colors.blue.shade300),
                          isDense: true,
                        ),
                        onFieldSubmitted: (val) {
                          if (val != doc.remarks) {
                            _updateField(doc.id, 'remarks', val);
                          }
                        },
                      ),
                    )
                  ),
                  DataCell(
                    Switch(
                      value: doc.remarks.contains('[SHARED]'),
                      onChanged: (val) {
                        String newRemarks = doc.remarks.replaceAll('[SHARED]', '').trim();
                        if (val) newRemarks += '${newRemarks.isEmpty ? '' : ' '}[SHARED]';
                        
                        setState(() {
                          _documents[index] = ClientDocument(
                            id: doc.id, clientId: doc.clientId, clientName: doc.clientName,
                            documentName: doc.documentName, storagePath: doc.storagePath,
                            ogCopy: doc.ogCopy, remarks: newRemarks, createdAt: doc.createdAt,
                            verificationStatus: doc.verificationStatus, rejectionReason: doc.rejectionReason
                          );
                        });
                        _updateField(doc.id, 'remarks', newRemarks);
                      },
                      activeThumbColor: AppTheme.primaryColor,
                    ),
                  ),
                  DataCell(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (doc.verificationStatus == 'Under Verification') ...[
                          IconButton(
                            icon: const Icon(Icons.check_circle_outline_rounded, color: Colors.green, size: 20),
                            onPressed: () => _approveDocument(doc),
                            tooltip: 'Approve Document',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.green.shade50,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(Icons.cancel_outlined, color: Colors.red, size: 20),
                            onPressed: () => _rejectDocument(doc),
                            tooltip: 'Reject Document',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.red.shade50,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        IconButton(
                          icon: const Icon(Icons.cloud_download_rounded, color: AppTheme.primaryColor, size: 20),
                          onPressed: () => _downloadFile(doc),
                          tooltip: 'Download Document',
                          style: IconButton.styleFrom(
                            backgroundColor: AppTheme.primaryColor.withValues(alpha: 0.1),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        if (_isAdmin) ...[
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 20),
                            onPressed: () => _deleteDocument(doc),
                            tooltip: 'Delete Log',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.red.shade50,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ],
                      ],
                    )
                  ),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }
}
