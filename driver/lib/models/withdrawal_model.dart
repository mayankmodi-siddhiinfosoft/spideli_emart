import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/models/withdraw_method_model.dart';

class WithdrawalModel {
  String? amount;
  String? adminNote;
  String? note;
  String? id;
  Timestamp? paidDate;
  String? paymentStatus;
  String? vendorID;
  String? driverID;
  String? withdrawMethod;

  /// The operator and number of a MyCoolPay withdrawal (`withdrawMethod:
  /// 'mycoolpay'`, APP-SPEC-92 §7), for the admin who pays it.
  MyCoolPayWithdraw? myCoolPay;

  WithdrawalModel({this.amount, this.adminNote, this.note, this.id, this.paidDate, this.driverID, this.paymentStatus, this.vendorID, this.withdrawMethod, this.myCoolPay});

  WithdrawalModel.fromJson(Map<String, dynamic> json) {
    amount = json['amount'] == null ? "0.0" : json['amount'].toString();
    adminNote = json['adminNote'];
    note = json['note'];
    id = json['id'];
    paidDate = json['paidDate'];
    paymentStatus = json['paymentStatus'];
    vendorID = json['vendorID'];
    withdrawMethod = json['withdrawMethod'];
    driverID = json['driverID'];
    myCoolPay = json['mycoolpay'] is Map ? MyCoolPayWithdraw.fromJson(Map<String, dynamic>.from(json['mycoolpay'] as Map)) : null;
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['amount'] = amount;
    data['adminNote'] = adminNote;
    data['note'] = note;
    data['id'] = id;
    data['paidDate'] = paidDate;
    data['paymentStatus'] = paymentStatus;
    data['vendorID'] = vendorID;
    data['driverID'] = driverID;
    data['withdrawMethod'] = withdrawMethod;
    if (myCoolPay != null) data['mycoolpay'] = myCoolPay!.toJson();
    return data;
  }
}
