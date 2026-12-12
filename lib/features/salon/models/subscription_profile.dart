class SubscriptionProfile {
  const SubscriptionProfile({
    required this.id,
    required this.name,
    required this.email,
    required this.accessStatus,
    required this.plan,
    required this.manualRelease,
    required this.trialStart,
    required this.trialEnd,
    required this.googleSubscriptionStatus,
    required this.googleSubscriptionExpiresAt,
  });

  final String id;
  final String name;
  final String email;
  final String accessStatus;
  final String plan;
  final bool manualRelease;
  final DateTime? trialStart;
  final DateTime? trialEnd;
  final String? googleSubscriptionStatus;
  final DateTime? googleSubscriptionExpiresAt;

  bool get hasGoogleSubscription => googleSubscriptionStatus != null;

  bool get hasActiveGoogleSubscription => canAccess(
    accessStatus: 'pendente',
    manualRelease: false,
    trialStart: null,
    trialEnd: null,
    googleSubscriptionStatus: googleSubscriptionStatus,
    googleSubscriptionExpiresAt: googleSubscriptionExpiresAt,
  );

  bool get isExpiredWithoutAccess {
    final now = DateTime.now();
    return accessStatus != 'bloqueado' &&
        accessStatus != 'recusado' &&
        trialStart != null &&
        !trialStart!.isAfter(now) &&
        trialEnd != null &&
        !trialEnd!.isAfter(now) &&
        !canAccess(
          accessStatus: accessStatus,
          manualRelease: manualRelease,
          trialStart: trialStart,
          trialEnd: trialEnd,
          googleSubscriptionStatus: googleSubscriptionStatus,
          googleSubscriptionExpiresAt: googleSubscriptionExpiresAt,
          now: now,
        );
  }

  static bool canAccess({
    required String? accessStatus,
    required bool manualRelease,
    required DateTime? trialStart,
    required DateTime? trialEnd,
    required String? googleSubscriptionStatus,
    required DateTime? googleSubscriptionExpiresAt,
    DateTime? now,
  }) {
    if (accessStatus == 'bloqueado' || accessStatus == 'recusado') {
      return false;
    }

    final currentTime = now ?? DateTime.now();
    return accessStatus == 'cortesia' ||
        manualRelease ||
        accessStatus == 'ativo' ||
        (trialStart != null &&
            !trialStart.isAfter(currentTime) &&
            trialEnd != null &&
            trialEnd.isAfter(currentTime)) ||
        (googleSubscriptionStatus == 'active' &&
            googleSubscriptionExpiresAt != null &&
            googleSubscriptionExpiresAt.isAfter(currentTime));
  }

  factory SubscriptionProfile.fromMap(Map<String, dynamic> map) {
    return SubscriptionProfile(
      id: map['id'] as String,
      name: map['nome'] as String,
      email: map['email'] as String,
      accessStatus: map['status_acesso'] as String,
      plan: map['plano_assinatura'] as String,
      manualRelease:
          map['liberacao_manual'] == true || map['status_acesso'] == 'ativo',
      trialStart: _dateTime(map['trial_inicio_em']),
      trialEnd: _dateTime(map['trial_fim_em']),
      googleSubscriptionStatus: map['google_assinatura_status'] as String?,
      googleSubscriptionExpiresAt: _dateTime(
        map['google_assinatura_expira_em'],
      ),
    );
  }

  static DateTime? _dateTime(dynamic value) {
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}
