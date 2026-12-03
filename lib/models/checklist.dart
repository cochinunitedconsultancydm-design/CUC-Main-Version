class Checklist {
  final dynamic id;
  final String title;
  final String? description;
  final int? managerId;
  final int? responsibleId;
  final String status; // Pending, Completed, Not Completed, Postponed
  final String? remarks;
  final String? reason;
  final String? dueDate;
  final String? createdAt;
  final String? updatedAt;
  final String? startTime;
  final String? endTime;

  // Joined fields
  final String? managerName;
  final String? responsibleName;

  // Connected Work
  final dynamic dealId;
  final String? dealName;
  
  final String priority;

  Checklist({
    this.id,
    required this.title,
    this.description,
    this.managerId,
    this.responsibleId,
    this.status = 'Pending',
    this.remarks,
    this.reason,
    this.dueDate,
    this.createdAt,
    this.updatedAt,
    this.startTime,
    this.endTime,
    this.managerName,
    this.responsibleName,
    this.dealId,
    this.dealName,
    this.priority = 'Medium',
  });

  factory Checklist.fromMap(Map<String, dynamic> map) {
    final rawDesc = map['description'] as String? ?? '';
    dynamic parsedDealId;
    String? parsedDealName;
    String cleanDesc = rawDesc;
    String parsedPriority = 'Medium';

    final priorityRegExp = RegExp(
      r'\[PRIORITY\]\s*(High|Medium|Low)',
      caseSensitive: false,
    );
    final priorityMatch = priorityRegExp.firstMatch(rawDesc);
    if (priorityMatch != null) {
      parsedPriority = priorityMatch.group(1) ?? 'Medium';
      cleanDesc = cleanDesc.replaceAll(priorityMatch.group(0)!, '').trim();
    }

    String? parsedStartTime;
    final startMatch = RegExp(r'\[START_TIME\]\s*(.*?)(?=\n|\[|$)', caseSensitive: false).firstMatch(cleanDesc);
    if (startMatch != null) {
      parsedStartTime = startMatch.group(1)?.trim();
      cleanDesc = cleanDesc.replaceAll(startMatch.group(0)!, '').trim();
    }

    String? parsedEndTime;
    final endMatch = RegExp(r'\[END_TIME\]\s*(.*?)(?=\n|\[|$)', caseSensitive: false).firstMatch(cleanDesc);
    if (endMatch != null) {
      parsedEndTime = endMatch.group(1)?.trim();
      cleanDesc = cleanDesc.replaceAll(endMatch.group(0)!, '').trim();
    }

    final regExp = RegExp(
      r'\[CONNECTED_WORK\]\s*\n\s*DealId:\s*([^\r\n]+)\s*\n\s*DealName:\s*(.*?)$',
      multiLine: true,
      caseSensitive: false,
    );

    final match = regExp.firstMatch(cleanDesc);
    if (match != null) {
      parsedDealId = match.group(1);
      parsedDealName = match.group(2)?.trim();
      final index = cleanDesc.indexOf('[CONNECTED_WORK]');
      if (index != -1) {
        cleanDesc = cleanDesc.substring(0, index).trim();
      }
    }

    return Checklist(
      id: map['id'],
      title: map['title'],
      description: cleanDesc,
      managerId: map['manager_id'],
      responsibleId: map['responsible_id'],
      status: map['status'] ?? 'Pending',
      remarks: map['remarks'],
      reason: map['reason'],
      dueDate: map['due_date']?.toString(),
      createdAt: map['created_at']?.toString(),
      updatedAt: map['updated_at']?.toString(),
      managerName: map['manager_name'],
      responsibleName: map['responsible_name'],
      dealId: parsedDealId,
      dealName: parsedDealName,
      priority: parsedPriority,
      startTime: parsedStartTime,
      endTime: parsedEndTime,
    );
  }

  Map<String, dynamic> toMap() {
    String finalDesc = description ?? '';
    if (dealId != null && dealName != null) {
      final index = finalDesc.indexOf('[CONNECTED_WORK]');
      if (index != -1) {
        finalDesc = finalDesc.substring(0, index).trim();
      }
      finalDesc = "$finalDesc\n\n[CONNECTED_WORK]\nDealId: $dealId\nDealName: $dealName";
    }
    if (startTime != null) {
      finalDesc = "$finalDesc\n[START_TIME] $startTime";
    }
    if (endTime != null) {
      finalDesc = "$finalDesc\n[END_TIME] $endTime";
    }

    return {
      if (id != null) 'id': id,
      'title': title,
      'description': finalDesc.trim(),
      'manager_id': managerId,
      'responsible_id': responsibleId,
      'status': status,
      'remarks': remarks,
      'reason': reason,
      'due_date': dueDate,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }
}
