package eu.fotoly.fotoly_mobile

import android.os.Handler
import android.os.Looper
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingFlowParams.ProductDetailsParams.SubscriptionProductReplacementParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal class PlayBilling(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
) {
    private data class Checkout(
        val result: MethodChannel.Result,
        val productId: String,
        val accountId: String,
    )

    private val channel = MethodChannel(messenger, "eu.fotoly/google_play_billing")
    private val updates = MethodChannel(messenger, "eu.fotoly/google_play_updates")
    private val waiters = mutableListOf<(BillingResult) -> Unit>()
    private var checkout: Checkout? = null
    private val handler = Handler(Looper.getMainLooper())
    private var checkoutTimeout: Runnable? = null
    private var closed = false

    private val client = BillingClient.newBuilder(activity)
        .setListener { result, purchases ->
            activity.runOnUiThread {
                val current = checkout
                if (result.responseCode == BillingResponseCode.OK) {
                    if (!purchases.isNullOrEmpty()) {
                        completeMatchingCheckout(purchases)
                        updates.invokeMethod("purchasesUpdated", null)
                    }
                } else if (current != null) {
                    clearCheckout()
                    if (result.responseCode == BillingResponseCode.USER_CANCELED) {
                        current.result.success(emptyList<Any>())
                    } else {
                        sendError(current.result, result, started = true)
                    }
                }
            }
        }
        .enablePendingPurchases(
            PendingPurchasesParams.newBuilder().enableOneTimeProducts().enablePrepaidPlans().build()
        )
        .enableAutoServiceReconnection()
        .build()

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "products" -> {
                val ids = call.argument<List<String>>("productIds").orEmpty().distinct()
                if (ids.isEmpty()) {
                    result.success(emptyList<Any>())
                    return
                }
                queryProducts(ids, result) { products ->
                    result.success(products.flatMap { product ->
                        basePlans(product).map { offer ->
                            val phase = offer.pricingPhases.pricingPhaseList.single()
                            mapOf(
                                "productId" to product.productId,
                                "basePlanId" to offer.basePlanId,
                                "price" to phase.formattedPrice,
                                "billingPeriod" to phase.billingPeriod,
                            )
                        }
                    })
                }
            }
            "purchases" -> queryPurchases(result) { purchases ->
                result.success(purchases.map(::encodePurchase))
            }
            "buy" -> {
                val productId = call.argument<String>("productId")
                val basePlanId = call.argument<String>("basePlanId")
                val accountId = call.argument<String>("accountId")
                val billingPeriod = call.argument<String>("billingPeriod")
                if (productId.isNullOrBlank() || basePlanId.isNullOrBlank() ||
                    accountId.isNullOrBlank() || billingPeriod.isNullOrBlank()) {
                    result.error("not_started", null, null)
                    return
                }
                val oldToken = call.argument<String>("replacementToken")
                val oldProductId = call.argument<String>("replacementProductId")
                queryProducts(listOf(productId), result) { products ->
                    val product = products.firstOrNull { it.productId == productId }
                    val offer = product?.let {
                        basePlans(it).firstOrNull { plan ->
                            plan.basePlanId == basePlanId &&
                                plan.pricingPhases.pricingPhaseList.single().billingPeriod == billingPeriod
                        }
                    }
                    if (product == null || offer == null) {
                        result.error("not_started", null, null)
                    } else {
                        launch(result, product, offer, accountId, oldToken, oldProductId)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun basePlans(product: ProductDetails): List<ProductDetails.SubscriptionOfferDetails> =
        product.subscriptionOfferDetails.orEmpty().filter {
            it.offerId == null && it.pricingPhases.pricingPhaseList.singleOrNull()?.recurrenceMode ==
                ProductDetails.RecurrenceMode.INFINITE_RECURRING
        }

    private fun queryProducts(
        productIds: List<String>,
        result: MethodChannel.Result,
        onSuccess: (List<ProductDetails>) -> Unit,
    ) = whenConnected(result) {
        val params = QueryProductDetailsParams.newBuilder().setProductList(
            productIds.map { id ->
                QueryProductDetailsParams.Product.newBuilder().setProductId(id)
                    .setProductType(BillingClient.ProductType.SUBS).build()
            }
        ).build()
        client.queryProductDetailsAsync(params) { response, products ->
            activity.runOnUiThread {
                if (response.responseCode == BillingResponseCode.OK) {
                    onSuccess(products.productDetailsList)
                } else {
                    sendError(result, response)
                }
            }
        }
    }

    private fun queryPurchases(result: MethodChannel.Result, onSuccess: (List<Purchase>) -> Unit) =
        whenConnected(result) {
            val params = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
            client.queryPurchasesAsync(params) { response, purchases ->
                activity.runOnUiThread {
                    if (response.responseCode == BillingResponseCode.OK) {
                        completeMatchingCheckout(purchases)
                        onSuccess(purchases)
                    } else {
                        sendError(result, response)
                    }
                }
            }
        }

    private fun launch(
        result: MethodChannel.Result,
        product: ProductDetails,
        offer: ProductDetails.SubscriptionOfferDetails,
        accountId: String,
        oldToken: String?,
        oldProductId: String?,
    ) {
        if (closed || checkout != null) {
            result.error("not_started", null, null)
            return
        }
        val selection = BillingFlowParams.ProductDetailsParams.newBuilder()
            .setProductDetails(product).setOfferToken(offer.offerToken)
        val flow = BillingFlowParams.newBuilder().setObfuscatedAccountId(accountId)
        if (oldToken != null && oldProductId != null) {
            selection.setSubscriptionProductReplacementParams(
                SubscriptionProductReplacementParams.newBuilder()
                    .setOldProductId(oldProductId)
                    .setReplacementMode(SubscriptionProductReplacementParams.ReplacementMode.CHARGE_FULL_PRICE)
                    .build()
            )
            flow.setSubscriptionUpdateParams(
                BillingFlowParams.SubscriptionUpdateParams.newBuilder().setOldPurchaseToken(oldToken).build()
            )
        }
        checkout = Checkout(result, product.productId, accountId)
        val response = client.launchBillingFlow(
            activity, flow.setProductDetailsParamsList(listOf(selection.build())).build()
        )
        if (response.responseCode != BillingResponseCode.OK) {
            clearCheckout()
            sendError(result, response)
        } else if (checkout != null) {
            val timeout = Runnable {
                clearCheckout()?.result?.error("unavailable", null, null)
            }
            checkoutTimeout = timeout
            handler.postDelayed(timeout, 15 * 60 * 1000L)
        }
    }

    private fun completeMatchingCheckout(purchases: List<Purchase>) {
        val current = checkout ?: return
        val matches = purchases.filter {
            current.productId in it.products &&
                it.accountIdentifiers?.obfuscatedAccountId == current.accountId
        }
        if (matches.isNotEmpty()) {
            clearCheckout()
            current.result.success(matches.map(::encodePurchase))
        }
    }

    private fun clearCheckout(): Checkout? {
        checkoutTimeout?.let(handler::removeCallbacks)
        checkoutTimeout = null
        val current = checkout
        checkout = null
        return current
    }

    private fun whenConnected(result: MethodChannel.Result, action: () -> Unit) {
        if (closed) {
            result.error("not_started", null, null)
            return
        }
        if (client.isReady) {
            action()
            return
        }
        waiters.add { response ->
            if (response.responseCode == BillingResponseCode.OK && !closed) {
                action()
            } else {
                sendError(result, response)
            }
        }
        if (waiters.size > 1) return
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(response: BillingResult) {
                activity.runOnUiThread { notifyConnection(response) }
            }
            override fun onBillingServiceDisconnected() {
                activity.runOnUiThread {
                    notifyConnection(BillingResult.newBuilder()
                        .setResponseCode(BillingResponseCode.SERVICE_DISCONNECTED).build())
                }
            }
        })
    }

    private fun notifyConnection(response: BillingResult) {
        val callbacks = waiters.toList()
        waiters.clear()
        callbacks.forEach { it(response) }
    }

    private fun encodePurchase(purchase: Purchase): Map<String, Any> = mapOf(
        "token" to purchase.purchaseToken,
        "productIds" to purchase.products,
        "pending" to (purchase.purchaseState == Purchase.PurchaseState.PENDING),
    )

    private fun sendError(result: MethodChannel.Result, response: BillingResult, started: Boolean = false) {
        val code = when {
            response.responseCode == BillingResponseCode.ITEM_ALREADY_OWNED -> "already_owned"
            !started -> "not_started"
            else -> "unavailable"
        }
        result.error(code, null, response.responseCode)
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        clearCheckout()?.result?.error("unavailable", null, null)
        notifyConnection(BillingResult.newBuilder().setResponseCode(BillingResponseCode.SERVICE_DISCONNECTED).build())
        client.endConnection()
    }
}
