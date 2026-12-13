import 'dart:async';

import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class GooglePlaySubscriptionService {
  GooglePlaySubscriptionService(this._supabase);

  static const productId = 'plano_mensal_pro';

  final SupabaseClient _supabase;
  final InAppPurchase _store = InAppPurchase.instance;

  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  ProductDetails? _product;

  Future<void> initialize({
    required void Function(String message) onStatus,
    required void Function(Object error) onError,
  }) async {
    await _purchaseSubscription?.cancel();
    _purchaseSubscription = _store.purchaseStream.listen(
      (purchases) => _handlePurchases(
        purchases,
        onStatus: onStatus,
        onError: onError,
      ),
      onError: onError,
    );

    if (!await _store.isAvailable()) {
      throw StateError(
        'A loja de aplicativos não está disponível neste dispositivo.',
      );
    }

    final response = await _store.queryProductDetails({productId});
    if (response.error != null) {
      throw StateError(response.error!.message);
    }
    if (response.notFoundIDs.contains(productId) ||
        response.productDetails.isEmpty) {
      throw StateError(
        'A assinatura $productId não foi encontrada no Google Play.',
      );
    }

    _product = response.productDetails.first;
  }

  String get productPrice =>
      _product?.price ?? 'R\$ 29,90 por mês';

  Future<void> buy() async {
    final product = _product;
    if (product == null) {
      throw StateError(
        'Os detalhes da assinatura ainda não foram carregados.',
      );
    }
    await _store.buyNonConsumable(
      purchaseParam: PurchaseParam(productDetails: product),
    );
  }

  Future<void> restore() async {
    await _store.restorePurchases();
  }

  Future<void> _handlePurchases(
    List<PurchaseDetails> purchases, {
    required void Function(String message) onStatus,
    required void Function(Object error) onError,
  }) async {
    for (final purchase in purchases) {
      switch (purchase.status) {
        case PurchaseStatus.pending:
          onStatus('Pagamento pendente. Aguarde a confirmação do Google Play.');
          break;
        case PurchaseStatus.error:
          onError(purchase.error ?? StateError('Erro desconhecido na compra.'));
          break;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          await _syncPurchase(purchase, onStatus, onError);
          break;
        case PurchaseStatus.canceled:
          onStatus('Compra cancelada.');
          break;
      }
    }
  }

  Future<void> _syncPurchase(
    PurchaseDetails purchase,
    void Function(String message) onStatus,
    void Function(Object error) onError,
  ) async {
    final purchaseToken =
        purchase.verificationData.serverVerificationData;
    if (purchaseToken.isEmpty) {
      onError(StateError('O Google Play não retornou o token da compra.'));
      return;
    }

    try {
      final response = await _supabase.functions.invoke(
        'google-play-subscription',
        body: {
          'purchaseToken': purchaseToken,
          'subscriptionId': productId,
        },
      );
      if (response.status >= 400) {
        throw StateError(
          'Não foi possível confirmar a assinatura no servidor.',
        );
      }
      await _store.completePurchase(purchase);
      onStatus(
        purchase.status == PurchaseStatus.restored
            ? 'Assinatura restaurada com sucesso.'
            : 'Pagamento aprovado e assinatura confirmada.',
      );
    } catch (error) {
      onError(error);
    }
  }

  Future<void> dispose() async {
    await _purchaseSubscription?.cancel();
  }
}
