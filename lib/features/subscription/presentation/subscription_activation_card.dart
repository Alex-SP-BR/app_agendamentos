import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/google_play_subscription_service.dart';

class SubscriptionActivationCard extends StatefulWidget {
  const SubscriptionActivationCard({
    super.key,
    required this.supabase,
    this.onActivated,
  });

  final SupabaseClient supabase;
  final VoidCallback? onActivated;

  @override
  State<SubscriptionActivationCard> createState() =>
      _SubscriptionActivationCardState();
}

class _SubscriptionActivationCardState
    extends State<SubscriptionActivationCard> {
  GooglePlaySubscriptionService? _service;
  bool _loading = true;
  String _message = '';

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    if (Theme.of(context).platform != TargetPlatform.android) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = 'A assinatura está disponível no aplicativo Android.';
      });
      return;
    }

    try {
      final service = GooglePlaySubscriptionService(widget.supabase);
      await service.initialize(
        onStatus: _handleStatus,
        onError: (error) => _setMessage(
          'Não foi possível concluir a assinatura: $error',
        ),
      );
      if (!mounted) return;
      setState(() {
        _service = service;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = error.toString();
      });
    }
  }

  void _setMessage(String message) {
    if (!mounted) return;
    setState(() => _message = message);
  }

  void _handleStatus(String message) {
    _setMessage(message);
    if (message == 'Pagamento aprovado e assinatura confirmada.' ||
        message == 'Assinatura restaurada com sucesso.') {
      widget.onActivated?.call();
    }
  }

  @override
  void dispose() {
    _service?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final price = _service?.productPrice ?? 'R\$ 29,90 por mês';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Plano mensal Pro',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(price),
            const SizedBox(height: 12),
            if (_loading)
              const CircularProgressIndicator()
            else
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _service == null
                        ? null
                        : () async {
                            try {
                              await _service!.buy();
                            } catch (error) {
                              _setMessage(
                                'Não foi possível iniciar a assinatura: $error',
                              );
                            }
                          },
                    child: const Text('Assinar por R\$ 29,90/mês'),
                  ),
                  OutlinedButton(
                    onPressed: _service == null
                        ? null
                        : () async {
                            try {
                              await _service!.restore();
                              _setMessage(
                                'Verificando assinaturas existentes...',
                              );
                            } catch (error) {
                              _setMessage(
                                'Não foi possível restaurar: $error',
                              );
                            }
                          },
                    child: const Text('Restaurar assinatura'),
                  ),
                ],
              ),
            if (_message.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _message,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
