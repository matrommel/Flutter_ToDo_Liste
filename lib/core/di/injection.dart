// Core - Dependency Injection mit GetIt

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:get_it/get_it.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:matzo/core/config/supabase_config.dart';
import 'package:matzo/core/services/cloud_auth_service.dart';
import 'package:matzo/core/services/file_storage_service.dart';
import 'package:matzo/core/services/secure_session_storage.dart';
import 'package:matzo/data/datasources/remote/sync_remote_datasource.dart';
import 'package:matzo/data/sync/cloud_sync_controller.dart';
import 'package:matzo/data/sync/sync_local_store.dart';
import 'package:matzo/data/sync/sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:matzo/data/datasources/local/i_category_local_datasource.dart';
import 'package:matzo/data/datasources/local/i_todo_item_local_datasource.dart';
import 'package:matzo/data/datasources/local/category_local_datasource.dart';
import 'package:matzo/data/datasources/local/category_local_datasource_web.dart';
import 'package:matzo/data/datasources/local/database_helper.dart';
import 'package:matzo/data/datasources/local/todo_item_local_datasource.dart';
import 'package:matzo/data/datasources/local/todo_item_local_datasource_web.dart';
import 'package:matzo/data/repositories/category_repository_impl.dart';
import 'package:matzo/data/repositories/data_transfer_repository_impl.dart';
import 'package:matzo/data/repositories/todo_item_repository_impl.dart';
import 'package:matzo/domain/repositories/category_repository.dart';
import 'package:matzo/domain/repositories/data_transfer_repository.dart';
import 'package:matzo/domain/repositories/todo_item_repository.dart';
import 'package:matzo/domain/usecases/category/add_category.dart';
import 'package:matzo/domain/usecases/category/delete_category.dart';
import 'package:matzo/domain/usecases/category/get_categories.dart';
import 'package:matzo/domain/usecases/category/get_category_item_count.dart';
import 'package:matzo/domain/usecases/category/get_recursive_item_count.dart';
import 'package:matzo/domain/usecases/category/get_recursive_total_item_count.dart';
import 'package:matzo/domain/usecases/category/get_subcategories.dart';
import 'package:matzo/domain/usecases/category/get_subcategory_count.dart';
import 'package:matzo/domain/usecases/category/get_top_level_categories.dart';
import 'package:matzo/domain/usecases/category/reorder_categories.dart';
import 'package:matzo/domain/usecases/category/update_category.dart';
import 'package:matzo/domain/usecases/category/update_category_protection.dart';
import 'package:matzo/domain/usecases/data_transfer/export_data.dart';
import 'package:matzo/domain/usecases/data_transfer/import_data.dart';
import 'package:matzo/domain/usecases/todo_item/add_todo_item.dart';
import 'package:matzo/domain/usecases/todo_item/delete_todo_item.dart';
import 'package:matzo/domain/usecases/todo_item/edit_todo_item.dart';
import 'package:matzo/domain/usecases/todo_item/get_todo_items.dart';
import 'package:matzo/domain/usecases/todo_item/toggle_todo_item.dart';
import 'package:matzo/domain/usecases/todo_item/update_item_count.dart';
import 'package:matzo/domain/usecases/todo_item/update_item_order.dart';
import 'package:matzo/domain/usecases/todo_item/update_todo_item.dart';
import 'package:matzo/domain/usecases/search/search_todo_items.dart';
import 'package:matzo/presentation/category/bloc/category_cubit.dart';
import 'package:matzo/presentation/home/bloc/home_cubit.dart';
import 'package:matzo/presentation/settings/bloc/settings_cubit.dart';

final getIt = GetIt.instance;

Future<void> setupDependencies() async {
  // Initialize Hive for web
  if (kIsWeb) {
    await Hive.initFlutter();
  }

  // ============ Presentation Layer ============
  // Cubits (Factory = neue Instanz bei jedem Aufruf)
  getIt.registerFactory(
    () => HomeCubit(
      getTopLevelCategories: getIt(),
      getSubcategories: getIt(),
      addCategory: getIt(),
      updateCategory: getIt(),
      deleteCategory: getIt(),
      getRecursiveItemCount: getIt(),
      getRecursiveTotalItemCount: getIt(),
      reorderCategoriesUseCase: getIt(),
    ),
  );

  getIt.registerFactory(
    () => CategoryCubit(
      getTodoItems: getIt(),
      getSubcategories: getIt(),
      addTodoItem: getIt(),
      toggleTodoItem: getIt(),
      updateItemCount: getIt(),
      updateItemOrder: getIt(),
      updateTodoItem: getIt(),
      deleteTodoItem: getIt(),
    ),
  );

  getIt.registerFactory(
    () => SettingsCubit(
      exportDataUseCase: getIt(),
      importDataUseCase: getIt(),
      fileStorageService: getIt(),
      getCategories: getIt(),
    ),
  );

  // ============ Domain Layer ============
  // Use Cases
  getIt.registerLazySingleton(() => GetCategories(getIt()));
  getIt.registerLazySingleton(() => GetTopLevelCategories(getIt()));
  getIt.registerLazySingleton(() => GetSubcategories(getIt()));
  getIt.registerLazySingleton(() => AddCategory(getIt()));
  getIt.registerLazySingleton(() => UpdateCategory(getIt()));
  getIt.registerLazySingleton(() => DeleteCategory(getIt()));
  getIt.registerLazySingleton(() => GetCategoryItemCount(getIt()));
  getIt.registerLazySingleton(() => GetRecursiveItemCount(getIt()));
  getIt.registerLazySingleton(() => GetRecursiveTotalItemCount(getIt()));
  getIt.registerLazySingleton(() => GetSubcategoryCount(getIt()));
  getIt.registerLazySingleton(() => ReorderCategories(getIt()));
  getIt.registerLazySingleton(() => UpdateCategoryProtection(getIt()));

  getIt.registerLazySingleton(() => GetTodoItems(getIt()));
  getIt.registerLazySingleton(() => AddTodoItem(getIt()));
  getIt.registerLazySingleton(() => ToggleTodoItem(getIt()));
  getIt.registerLazySingleton(() => UpdateItemCount(getIt()));
  getIt.registerLazySingleton(() => UpdateItemOrder(getIt()));
  getIt.registerLazySingleton(() => UpdateTodoItem(getIt()));
  getIt.registerLazySingleton(() => DeleteTodoItem(getIt()));
  getIt.registerLazySingleton(() => EditTodoItem(getIt()));

  getIt.registerLazySingleton(() => SearchTodoItems(
    categoryRepository: getIt(),
    todoItemRepository: getIt(),
  ));

  getIt.registerLazySingleton(() => ExportDataUseCase(getIt(), getIt()));
  getIt.registerLazySingleton(() => ImportDataUseCase(getIt()));

  // ============ Data Layer ============
  // Repositories
  getIt.registerLazySingleton<CategoryRepository>(
    () => CategoryRepositoryImpl(getIt()),
  );
  getIt.registerLazySingleton<TodoItemRepository>(
    () => TodoItemRepositoryImpl(getIt()),
  );
  getIt.registerLazySingleton<DataTransferRepository>(
    () => DataTransferRepositoryImpl(getIt(), getIt()),
  );

  // Data Sources - Platform specific
  if (kIsWeb) {
    getIt.registerLazySingleton<ICategoryLocalDataSource>(() => CategoryLocalDataSourceWeb());
    getIt.registerLazySingleton<ITodoItemLocalDataSource>(() => TodoItemLocalDataSourceWeb());
  } else {
    getIt.registerLazySingleton<ICategoryLocalDataSource>(() => CategoryLocalDataSource(getIt()));
    getIt.registerLazySingleton<ITodoItemLocalDataSource>(() => TodoItemLocalDataSource(getIt()));
    // Database (nur für Mobile/Desktop)
    getIt.registerLazySingleton(() => DatabaseHelper.instance);
  }

  // ============ Core Services ============
  getIt.registerLazySingleton<IFileStorageService>(
    () => FileStorageService(),
  );

  // ============ Cloud-Sync (optional) ============
  if (SupabaseConfig.isEnabled) {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
      authOptions: const FlutterAuthClientOptions(
        localStorage: SecureSessionStorage(),
        detectSessionInUri: false,
      ),
    );
    final client = Supabase.instance.client;
    getIt.registerLazySingleton<ICloudAuthService>(
      () => SupabaseCloudAuthService(client.auth),
    );
    getIt.registerLazySingleton(
      () => SyncLocalStore(() => getIt<DatabaseHelper>().database),
    );
    getIt.registerLazySingleton(
      () => SyncService(
        local: getIt(),
        remote: SupabaseSyncRemoteDataSource(client),
        isSignedIn: () => getIt<ICloudAuthService>().isSignedIn,
      ),
    );
    getIt.registerLazySingleton(
      () => CloudSyncController(auth: getIt(), sync: getIt(), local: getIt())
        ..start(),
    );
  }
}

/// Startet den Cloud-Sync, falls konfiguriert.
void startCloudSync() {
  if (getIt.isRegistered<CloudSyncController>()) getIt<CloudSyncController>();
}

/// Controller für den Cloud-Sync, oder null wenn nicht konfiguriert.
CloudSyncController? get cloudSync => getIt.isRegistered<CloudSyncController>()
    ? getIt<CloudSyncController>()
    : null;
