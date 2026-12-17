import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kSelectedCategory = 'selected_category';
const _kSelectedProduct = 'selected_product';
const _kOnboarded = 'onboarding_complete';

/// Product categories
enum ProductCategory {
  monitoringIot(
    'Monitoring / IoT',
    'Real-time energy monitoring and IoT telemetry',
    true,
  ),
  chargeControllers(
    'Charge Controllers',
    'MPPT & PWM solar charge controllers',
    false,
  ),
  solarInverters(
    'Solar Inverters',
    'Off-grid and hybrid solar inverters',
    false,
  );

  final String displayName;
  final String description;
  final bool isAvailable;
  const ProductCategory(this.displayName, this.description, this.isAvailable);
}

/// Products within a category
class Product {
  final String id;
  final String name;
  final String subtitle;
  final String imagePath;
  final ProductCategory category;

  const Product({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.imagePath,
    required this.category,
  });
}

/// Available products.
///
/// Only the Energy Monitor ships today. Charge Controllers and Solar Inverters
/// have no products, so the onboarding screen shows a "Coming Soon" state for
/// those categories.
const kProducts = [
  Product(
    id: 'keravolt_monitor_v1',
    name: 'KeraVolt Energy Monitor',
    subtitle: 'Solar • Battery • Grid — Real-time IoT Telemetry',
    imagePath: 'assets/prod1.png',
    category: ProductCategory.monitoringIot,
  ),
];

/// Onboarding step tracker
class OnboardingState {
  final int currentStep;
  final ProductCategory? selectedCategory;
  final Product? selectedProduct;

  const OnboardingState({
    this.currentStep = 0,
    this.selectedCategory,
    this.selectedProduct,
  });

  OnboardingState copyWith({
    int? currentStep,
    ProductCategory? selectedCategory,
    Product? selectedProduct,
  }) {
    return OnboardingState(
      currentStep: currentStep ?? this.currentStep,
      selectedCategory: selectedCategory ?? this.selectedCategory,
      selectedProduct: selectedProduct ?? this.selectedProduct,
    );
  }
}

class OnboardingNotifier extends Notifier<OnboardingState> {
  @override
  OnboardingState build() => const OnboardingState();

  void setStep(int step) => state = state.copyWith(currentStep: step);

  void selectCategory(ProductCategory cat) {
    state = state.copyWith(selectedCategory: cat, currentStep: 2);
  }

  void selectProduct(Product product) {
    state = state.copyWith(selectedProduct: product, currentStep: 3);
  }

  Future<void> completeOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    if (state.selectedCategory != null) {
      await prefs.setString(_kSelectedCategory, state.selectedCategory!.name);
    }
    if (state.selectedProduct != null) {
      await prefs.setString(_kSelectedProduct, state.selectedProduct!.id);
    }
    await prefs.setBool(_kOnboarded, true);
  }
}

final onboardingProvider =
    NotifierProvider<OnboardingNotifier, OnboardingState>(() {
      return OnboardingNotifier();
    });
