import 'package:shopping_list/apps/calendar/calendar_app.dart';
import 'package:shopping_list/apps/groceries/groceries_app.dart';
import 'package:shopping_list/apps/gym/gym_app.dart';
import 'package:shopping_list/apps/home/home_app.dart';
import 'package:shopping_list/apps/receipts/receipts_app.dart';
import 'package:shopping_list/core/app/mini_app.dart';

/// Every mini-app in this build.
///
/// This list is the *only* place apps are enumerated. Adding one means adding
/// a line here — its schema, screens, feed rows and deep links all travel with
/// it through the `MiniApp` contract.
const List<MiniApp> installedApps = [
  GroceriesApp(),
  ReceiptsApp(),
  GymApp(),
  CalendarApp(),
  HomeApp(),
];
