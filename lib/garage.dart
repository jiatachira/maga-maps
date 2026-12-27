import 'package:flutter/material.dart';

import 'trips.dart';

class Profile {
  const Profile(
    this.id,
    this.name,
    this.bike,
    this.fuel,
    this.tank,
    this.left,
    this.engine,
  );
  final String id, name, fuel;
  final bool bike;
  final double tank, left;
  final Vehicle engine;
  double get range => left * engine.kmpl;
  Profile update(Vehicle v, [double? litres]) =>
      Profile(id, name, bike, fuel, tank, litres ?? left, v);
  Json toJson() => {
    'id': id,
    'name': name,
    'bike': bike,
    'fuel': fuel,
    'tank': tank,
    'left': left,
    'kmpl': engine.kmpl,
    'idle': engine.idle,
    'price': engine.price,
  };
  factory Profile.read(Json j) => Profile(
    j['id'],
    j['name'],
    j['bike'],
    j['fuel'],
    j['tank'],
    j['left'],
    Vehicle(kmpl: j['kmpl'], idle: j['idle'], price: j['price']),
  );
}

class Garage extends StatefulWidget {
  const Garage(this.profiles, this.selected, this.initial, {super.key});
  final List<Profile> profiles;
  final String? selected;
  final Profile initial;
  @override
  State<Garage> createState() => _GarageState();
}

class _GarageState extends State<Garage> {
  late final list = List.of(widget.profiles);
  late String? selected = widget.selected;
  Future<void> edit([Profile? old]) async {
    final p = await Navigator.push<Profile>(
      context,
      MaterialPageRoute(builder: (_) => ProfileForm(old ?? widget.initial)),
    );
    if (p != null && mounted) {
      setState(() {
        if (old == null) {
          list.add(p);
        } else {
          list[list.indexOf(old)] = p;
        }
        selected = p.id;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My vehicles')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Choose a profile to calculate fuel costs. Update the fuel level after filling up. Range is an estimate.',
          ),
          RadioGroup<String>(
            groupValue: selected ?? '',
            onChanged: (value) =>
                setState(() => selected = value == '' ? null : value),
            child: Column(
              children: [
                const RadioListTile<String>(
                  title: Text('Default car / bike'),
                  value: '',
                ),
                for (final p in list)
                  Card(
                    child: Column(
                      children: [
                        RadioListTile<String>(
                          value: p.id,
                          title: Text(p.name),
                          subtitle: Text(
                            '${p.fuel}  ·  ${p.engine.kmpl} km/L\n${p.left.toStringAsFixed(1)} / ${p.tank} L  ·  ~${p.range.round()} km left',
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: LinearProgressIndicator(
                            value: p.left / p.tank,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        Row(
                          children: [
                            const SizedBox(width: 16),
                            Icon(
                              p.bike ? Icons.two_wheeler : Icons.directions_car,
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: () => edit(p),
                              child: const Text('Edit'),
                            ),
                            IconButton(
                              tooltip: 'Remove profile',
                              onPressed: () => setState(() {
                                list.remove(p);
                                if (selected == p.id) selected = null;
                              }),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => edit(),
            icon: const Icon(Icons.add),
            label: const Text('Add vehicle'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, (list, selected)),
            child: const Text('Save vehicles'),
          ),
        ],
      ),
    ),
  );
}

class ProfileForm extends StatefulWidget {
  const ProfileForm(this.p, {super.key});
  final Profile p;
  @override
  State<ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<ProfileForm> {
  final key = GlobalKey<FormState>();
  late bool bike = widget.p.bike;
  late String fuel = widget.p.fuel;
  late final fields = [
    widget.p.name,
    '${widget.p.engine.kmpl}',
    '${widget.p.engine.idle}',
    '${widget.p.engine.price}',
    '${widget.p.tank}',
    '${widget.p.left}',
  ].map((v) => TextEditingController(text: v)).toList();
  @override
  void dispose() {
    for (final c in fields) {
      c.dispose();
    }
    super.dispose();
  }

  double value(int i) => double.tryParse(fields[i].text) ?? double.nan;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Vehicle profile')),
    body: SafeArea(
      child: Form(
        key: key,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.directions_car),
                    label: Text('Car'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.two_wheeler),
                    label: Text('Bike'),
                  ),
                ],
                selected: {bike},
                onSelectionChanged: (v) => setState(() => bike = v.first),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: fuel,
                items: [
                  for (final f in [
                    'Petrol 92',
                    'Petrol 95',
                    'Diesel',
                    'Super diesel',
                  ])
                    DropdownMenuItem(value: f, child: Text(f)),
                ],
                onChanged: (v) => fuel = v!,
              ),
              for (final (i, label) in [
                'Vehicle name',
                'Efficiency (km/L)',
                'Idle consumption (L/h)',
                'Price per litre (LKR)',
                'Tank capacity (L)',
                'Fuel remaining (L)',
              ].indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TextFormField(
                    controller: fields[i],
                    decoration: InputDecoration(labelText: label),
                    keyboardType: i == 0
                        ? TextInputType.text
                        : const TextInputType.numberWithOptions(decimal: true),
                    validator: (_) {
                      if (i == 0) {
                        return fields[0].text.trim().isEmpty
                            ? 'Enter a name'
                            : null;
                      }
                      final n = value(i);
                      if (!n.isFinite ||
                          n < 0 ||
                          n > 100000 ||
                          n == 0 && i != 2 && i != 5) {
                        return 'Enter a valid amount';
                      }
                      if (i == 5 && n > value(4)) {
                        return 'Exceeds tank capacity';
                      }
                      return null;
                    },
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  if (key.currentState!.validate()) {
                    Navigator.pop(
                      context,
                      Profile(
                        widget.p.id.isEmpty
                            ? DateTime.now().microsecondsSinceEpoch.toString()
                            : widget.p.id,
                        fields[0].text.trim(),
                        bike,
                        fuel,
                        value(4),
                        value(5),
                        Vehicle(
                          kmpl: value(1),
                          idle: value(2),
                          price: value(3),
                        ),
                      ),
                    );
                  }
                },
                child: const Text('Use profile'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
