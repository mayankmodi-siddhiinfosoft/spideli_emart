class CollectionName {
  static const String users = "users";
  static const String zone = "zone";
  static const String onBoarding = "on_boarding";
  static const String referral = "referral";
  static const String sections = "sections";
  static const String serviceGroups = "service_groups";
  static const String bookedTable = "booked_table";
  static const String chatDriver = "chat_driver";
  static const String chatStore = "chat_store";
  static const String coupons = "coupons";
  static const String currencies = "currencies";
  static const String documents = "documents";
  static const String documentsVerify = "documents_verify";
  static const String driverPayouts = "driver_payouts";
  static const String dynamicNotification = "dynamic_notification";
  static const String emailTemplates = "email_templates";
  static const String favoriteItem = "favorite_item";
  static const String favoriteVendor = "favorite_vendor";
  static const String giftCards = "gift_cards";
  static const String giftPurchases = "gift_purchases";
  static const String bannerItems = "banner_items";
  static const String notifications = "notifications";

  /// The customer's Notification Center: `users/{customerId}/notifications/{id}`
  /// (`.claude/CUSTOMER-NOTIFICATIONS.md` §1).
  static const String userNotifications = "notifications";
  static const String payouts = "payouts";
  static const String vendorOrders = "vendor_orders";

  /// Delivery code per order (POD-OTP-CONTRACT). Read-only for the customer.
  static const String orderPod = "order_pod";
  static const String reviewAttributes = "review_attributes";
  static const String settings = "settings";
  static const String story = "story";
  static const String tax = "tax";
  static const String vendorAttributes = "vendor_attributes";
  static const String vendorCategories = "vendor_categories";
  static const String vendorProducts = "vendor_products";
  static const String vendors = "vendors";
  static const String wallet = "wallet";
  static const String withdrawMethod = "withdraw_method";
  static const String advertisements = "advertisements";
  static const String cashback = "cashback";
  static const String cashbackRedeem = "cashback_redeem";
  static const String currency = 'currencies';
  static const String brands = 'brands';
  static const String parcelCategory = 'parcel_categories';
  static const String parcelWeight = 'parcel_weight';
  static const String parcelOrders = "parcel_orders";
  static const String vehicleType = 'vehicle_type';
  static const String rides = 'rides';
  static const String popularDestinations = 'popular_destinations';
  static const String providerCategories = 'provider_categories';
  static const String providersServices = 'providers_services';
  static const String favoriteService = 'favorite_service';
  static const String itemsReview = 'items_review';
  static const String providersCoupons = 'providers_coupons';
  static const String providerOrders = 'provider_orders';
  static const String providersWorkers = 'providers_workers';
  static const String promos = 'promos';
  static const String parcelCoupons = 'parcel_coupons';
  static const String rentalVehicleType = 'rental_vehicle_type';
  static const String rentalPackages = 'rental_packages';
  static const String rentalCoupons = 'rental_coupons';
  static const String rentalOrders = 'rental_orders';
  static const String sos = 'SOS';
  static const String complaints = 'complaints';
  static const String chat = "chat";
  static const String regions = "regions";
  static const String subscriptionPlans = "subscription_plans";
  static const String subscriptionHistory = "subscription_history";
  static const String vendorSubscriptionPlans = "vendor_subscription_plans";
  static const String vendorSubscriptions = "vendor_subscriptions";
  static const String vendorSubscriptionPayments = "vendor_subscription_payments";

  // Client point 114 (APP-SPEC-114-PROVIDER-SUBSCRIPTIONS section 3): the
  // subscriptions a service provider sells to its clients. The customer reads
  // the plans and their own subscriptions, and creates checkout requests
  // only: the website's server writes the subscriptions and the payments.
  static const String providerSubscriptionPlans = "provider_subscription_plans";
  static const String providerSubscriptions = "provider_subscriptions";
  static const String providerSubscriptionCheckouts = "provider_subscription_checkouts";

  // Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 2): event tickets, sold by
  // Spideli in an Event section (`serviceTypeFlag: "event-service"`). The
  // customer reads the events, their categories and organizers, and their own
  // orders and tickets, and creates checkout requests only: the website's
  // server writes the orders, the tickets and the payments.
  static const String events = "events";
  static const String eventCategories = "event_categories";
  static const String eventOrganizers = "event_organizers";
  static const String eventCheckouts = "event_checkouts";
  static const String eventOrders = "event_orders";
  static const String eventTickets = "event_tickets";
}
