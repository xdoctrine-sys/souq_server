/* SOUQ admin pages (design 6.5). Plain JavaScript, no build step: every
 * write goes through the admin API (/api/v1/souq/admin, T7) with the session
 * cookie and the CSRF token of the page. A 409 reloads the data and tells the
 * admin, because someone else changed it in the meantime. */
(function () {
  'use strict';

  var API = '/api/v1/souq/admin';
  var root = document.getElementById('souq-admin');
  if (!root) return;

  var page = root.dataset.page;
  var locale = root.dataset.locale;
  var T = JSON.parse(root.dataset.strings || '{}');
  var csrf = document.querySelector('meta[name="csrf-token"]');

  // ---------------------------------------------------------------- helpers

  function t(key) {
    return T[key] || key;
  }

  function el(tag, attrs, children) {
    var node = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (key) {
      var value = attrs[key];
      if (value === null || value === undefined || value === false) return;
      if (key === 'text') node.textContent = value;
      else if (key.indexOf('on') === 0)
        node.addEventListener(key.slice(2), value);
      else if (key === 'dataset') Object.assign(node.dataset, value);
      else node.setAttribute(key, value === true ? '' : value);
    });
    (children || []).forEach(function (child) {
      if (child === null || child === undefined) return;
      node.appendChild(
        typeof child === 'string' ? document.createTextNode(child) : child,
      );
    });
    return node;
  }

  function clear(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
  }

  function label(row) {
    var name =
      locale === 'ar' ? row.name_ar || row.name_en : row.name_en || row.name_ar;
    return name;
  }

  var notice = el('div', {
    class: 'souq-admin-notice',
    role: 'status',
    'aria-live': 'polite',
  });

  function say(message, kind) {
    notice.className =
      'souq-admin-notice' + (kind ? ' souq-admin-notice--' + kind : '');
    notice.textContent = message || '';
  }

  function describe(body) {
    if (!body) return '';
    var parts = [body.error || ''];
    if (body.details) parts.push(JSON.stringify(body.details));
    return parts.join(' ');
  }

  // Resolves with the parsed body. Rejects with an Error carrying status and
  // body; a 409 is
  // reported here and the caller only has to reload.
  function api(method, path, payload) {
    var headers = { Accept: 'application/json' };
    if (csrf) headers['X-CSRF-Token'] = csrf.getAttribute('content');
    if (payload !== undefined) headers['Content-Type'] = 'application/json';
    return fetch(API + path, {
      method: method,
      credentials: 'same-origin',
      headers: headers,
      body: payload === undefined ? undefined : JSON.stringify(payload),
    }).then(
      function (response) {
        return response.text().then(function (text) {
          var body = null;
          try {
            body = text ? JSON.parse(text) : null;
          } catch (e) {
            body = { error: text };
          }
          if (response.ok) return body;
          if (response.status === 409)
            say(t('conflict') + ' (' + describe(body) + ')', 'warning');
          else say(t('error') + ' ' + describe(body), 'error');
          throw failure(response.status, body);
        });
      },
      function () {
        say(t('network_error'), 'error');
        throw failure(0, null);
      },
    );
  }

  function failure(status, body) {
    var error = new Error('SOUQ admin API ' + status);
    error.status = status;
    error.body = body;
    return error;
  }

  // Failures are already shown to the admin by api().
  function ignore() {
    return null;
  }

  function field(name, value, options) {
    options = options || {};
    var id = 'souq-' + name + '-' + Math.random().toString(36).slice(2, 8);
    var input;
    if (options.type === 'checkbox') {
      input = el('input', { id: id, name: name, type: 'checkbox' });
      input.checked = !!value;
    } else if (options.type === 'select') {
      input = el(
        'select',
        { id: id, name: name },
        options.choices.map(function (choice) {
          var option = el('option', { value: choice[0], text: choice[1] });
          if (
            String(choice[0]) ===
            String(value === null || value === undefined ? '' : value)
          )
            option.selected = true;
          return option;
        }),
      );
    } else if (options.type === 'textarea') {
      input = el('textarea', {
        id: id,
        name: name,
        rows: options.rows || 3,
        dir: options.dir || null,
      });
      input.value = value === null || value === undefined ? '' : value;
    } else {
      input = el('input', {
        id: id,
        name: name,
        type: options.type || 'text',
        dir: options.dir || null,
        readonly: options.readonly || null,
      });
      input.value = value === null || value === undefined ? '' : value;
    }
    return el(
      'div',
      {
        class:
          'souq-field' +
          (options.type === 'checkbox' ? ' souq-field--checkbox' : ''),
      },
      [el('label', { for: id, text: t(name) }), input],
    );
  }

  // Reads the inputs of a form back into a payload. Empty text becomes null,
  // numbers become numbers, checkboxes become booleans.
  function read(form, names, numeric) {
    var payload = {};
    names.forEach(function (name) {
      var input = form.querySelector('[name="' + name + '"]');
      if (!input) return;
      if (input.type === 'checkbox') payload[name] = input.checked;
      else if (input.value === '') payload[name] = null;
      else if (numeric && numeric.indexOf(name) >= 0)
        payload[name] = Number(input.value);
      else payload[name] = input.value;
    });
    return payload;
  }

  function buttons(list) {
    return el('div', { class: 'souq-actions' }, list);
  }

  function button(text, onclick, kind) {
    return el('button', {
      type: 'button',
      class: 'button' + (kind ? ' button-' + kind : ''),
      text: text,
      onclick: onclick,
    });
  }

  // A delete button that asks for a second click instead of a browser dialog.
  function deleteButton(onconfirm) {
    var armed = false;
    var node = button(
      t('delete'),
      function () {
        if (!armed) {
          armed = true;
          node.textContent = t('confirm_delete');
          node.classList.add('souq-armed');
          return;
        }
        onconfirm();
      },
      'secondary',
    );
    return node;
  }

  // -------------------------------------------------------------- categories

  function categoriesPage() {
    var tree = el('div', { class: 'souq-tree-wrapper' });
    var panel = el('section', { class: 'souq-panel', 'aria-live': 'polite' });
    var state = { categories: [], byId: {}, definitions: [] };

    root.appendChild(el('p', { class: 'souq-hint', text: t('drag_hint') }));
    root.appendChild(
      buttons([
        button(t('add_root'), function () {
          editCategory(null, null);
        }),
        button(
          t('reload'),
          function () {
            load();
          },
          'secondary',
        ),
      ]),
    );
    root.appendChild(el('div', { class: 'souq-columns' }, [tree, panel]));

    function index(nodes) {
      nodes.forEach(function (node) {
        state.byId[node.id] = node;
        index(node.children);
      });
    }

    function load() {
      return api('GET', '/categories').then(function (body) {
        state.categories = body.categories;
        state.byId = {};
        index(body.categories);
        render();
        return body;
      });
    }

    function render() {
      clear(tree);
      tree.appendChild(list(state.categories, null));
      Array.prototype.forEach.call(
        tree.querySelectorAll('ul.souq-tree'),
        function (ul) {
          window.Sortable.create(ul, {
            group: 'souq-tree',
            handle: '.souq-handle',
            animation: 120,
            fallbackOnBody: true,
            swapThreshold: 0.65,
            onEnd: onDrop,
          });
        },
      );
    }

    function list(nodes, parentId) {
      return el(
        'ul',
        { class: 'souq-tree', dataset: { parentId: parentId || '' } },
        nodes.map(function (node) {
          var badges = [];
          if (!node.active)
            badges.push(
              el('span', { class: 'souq-badge', text: t('inactive') }),
            );
          if (!node.listable)
            badges.push(
              el('span', {
                class: 'souq-badge souq-badge--muted',
                text: t('not_listable'),
              }),
            );
          return el(
            'li',
            { class: 'souq-node', dataset: { id: node.id, code: node.code } },
            [
              el(
                'div',
                {
                  class:
                    'souq-row' + (node.active ? '' : ' souq-row--inactive'),
                },
                [
                  el('span', {
                    class: 'souq-handle',
                    title: node.code,
                    'aria-hidden': 'true',
                    text: '⋮⋮',
                  }),
                  el(
                    'button',
                    {
                      type: 'button',
                      class: 'souq-label',
                      onclick: function () {
                        editCategory(node, null);
                      },
                    },
                    [
                      el('bdi', { text: label(node) }),
                      ' ',
                      el('code', { text: node.code }),
                    ],
                  ),
                ].concat(badges),
              ),
              list(node.children, node.id),
            ],
          );
        }),
      );
    }

    function onDrop(event) {
      if (event.from === event.to && event.oldIndex === event.newIndex) return;
      var node = state.byId[event.item.dataset.id];
      var parentId = event.to.dataset.parentId || null;
      api('POST', '/categories/' + node.id + '/move', {
        parent_id: parentId,
        position: event.newIndex,
        lock_version: node.lock_version,
      })
        .then(function () {
          say(t('saved'), 'success');
          return load();
        })
        .catch(function () {
          return load();
        })
        .catch(ignore);
    }

    function editCategory(node, parentId) {
      clear(panel);
      var isNew = !node;
      var data = node || { parent_id: parentId, active: true, listable: true };
      var form = el(
        'form',
        {
          class: 'souq-form',
          onsubmit: function (e) {
            e.preventDefault();
          },
        },
        [
          el('h2', {
            text: isNew
              ? t('new_category')
              : t('edit_category') + ' — ' + data.code,
          }),
          field('code', data.code, { readonly: !isNew }),
          el('div', { class: 'souq-pair' }, [
            field('name_en', data.name_en, { dir: 'ltr' }),
            field('name_ar', data.name_ar, { dir: 'rtl' }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('description_en', data.description_en, {
              type: 'textarea',
              dir: 'ltr',
            }),
            field('description_ar', data.description_ar, {
              type: 'textarea',
              dir: 'rtl',
            }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('hashtag', data.hashtag, { dir: 'ltr' }),
            field('hashtag_ar', data.hashtag_ar, { dir: 'rtl' }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('icon', data.icon),
            field('color', data.color),
          ]),
          field('cover_url', data.cover_url, { dir: 'ltr' }),
          field('active', data.active, { type: 'checkbox' }),
          field('listable', data.listable, { type: 'checkbox' }),
        ],
      );
      var names = [
        'name_en',
        'name_ar',
        'description_en',
        'description_ar',
        'hashtag',
        'hashtag_ar',
        'icon',
        'color',
        'cover_url',
        'active',
        'listable',
      ];
      var actions = [];
      if (isNew) {
        actions.push(
          button(t('create'), function () {
            var payload = read(form, ['code'].concat(names));
            payload.parent_id = data.parent_id || null;
            api('POST', '/categories', payload)
              .then(function (body) {
                say(t('saved'), 'success');
                return load().then(function () {
                  editCategory(state.byId[body.category.id], null);
                  return null;
                });
              })
              .catch(ignore);
          }),
        );
      } else {
        actions.push(
          button(t('save'), function () {
            var payload = read(form, names);
            payload.lock_version = data.lock_version;
            api('PATCH', '/categories/' + data.id, payload)
              .then(function () {
                say(t('saved'), 'success');
                return load().then(function () {
                  editCategory(state.byId[data.id], null);
                  return null;
                });
              })
              .catch(function (error) {
                if (error.status === 409)
                  return load().then(function () {
                    editCategory(state.byId[data.id], null);
                    return null;
                  });
                return null;
              })
              .catch(ignore);
          }),
        );
        actions.push(
          button(
            t('add_child'),
            function () {
              editCategory(null, data.id);
            },
            'secondary',
          ),
        );
        actions.push(
          deleteButton(function () {
            api('DELETE', '/categories/' + data.id, {
              lock_version: data.lock_version,
            })
              .then(function () {
                say(t('saved'), 'success');
                clear(panel);
                load();
              })
              .catch(function (error) {
                return error.status === 409 ? load() : null;
              })
              .catch(ignore);
          }),
        );
      }
      actions.push(
        button(
          t('cancel'),
          function () {
            clear(panel);
          },
          'secondary',
        ),
      );
      form.appendChild(buttons(actions));
      panel.appendChild(form);
      if (!isNew) rulesEditor(data);
    }

    function definitions() {
      if (state.definitions.length) return Promise.resolve(state.definitions);
      return api('GET', '/attribute_definitions').then(function (body) {
        state.definitions = body.attribute_definitions;
        return state.definitions;
      });
    }

    function rulesEditor(category) {
      var section = el('section', { class: 'souq-rules' }, [
        el('h3', { text: t('rules') }),
        el('p', { class: 'souq-hint', text: t('rules_hint') }),
      ]);
      panel.appendChild(section);
      Promise.all([
        definitions(),
        api('GET', '/categories/' + category.id + '/attributes'),
      ])
        .then(function (results) {
          drawRules(section, category, results[0], results[1]);
        })
        .catch(ignore);
    }

    function drawRules(section, category, defs, body) {
      var table = el('table', { class: 'table souq-rules-table' }, [
        el('thead', {}, [
          el(
            'tr',
            {},
            [
              'definition',
              'mode',
              'required',
              'position',
              'config',
              'condition',
              '',
            ].map(function (key) {
              return el('th', { text: key ? t(key) : '' });
            }),
          ),
        ]),
      ]);
      var tbody = el('tbody');
      table.appendChild(tbody);
      var choices = defs.map(function (def) {
        return [def.code, label(def) + ' (' + def.code + ')'];
      });

      function row(rule) {
        var json = function (value) {
          return value === null || value === undefined
            ? ''
            : JSON.stringify(value);
        };
        var tr = el('tr', {}, [
          el('td', {}, [
            el(
              'select',
              { name: 'definition' },
              choices.map(function (c) {
                var o = el('option', { value: c[0], text: c[1] });
                if (c[0] === rule.definition) o.selected = true;
                return o;
              }),
            ),
          ]),
          el('td', {}, [
            el(
              'select',
              { name: 'mode' },
              ['enable', 'override', 'disable'].map(function (m) {
                var o = el('option', { value: m, text: m });
                if (m === rule.mode) o.selected = true;
                return o;
              }),
            ),
          ]),
          el('td', {}, [
            el(
              'select',
              { name: 'required' },
              [
                ['', t('inherited')],
                ['true', t('yes')],
                ['false', t('no')],
              ].map(function (c) {
                var o = el('option', { value: c[0], text: c[1] });
                if (
                  c[0] ===
                  (rule.required === null || rule.required === undefined
                    ? ''
                    : String(rule.required))
                )
                  o.selected = true;
                return o;
              }),
            ),
          ]),
          el('td', {}, [
            el('input', {
              name: 'position',
              type: 'number',
              min: 0,
              value:
                rule.position === null || rule.position === undefined
                  ? ''
                  : rule.position,
            }),
          ]),
          el('td', {}, [
            el('input', {
              name: 'config',
              dir: 'ltr',
              value: json(
                rule.config && Object.keys(rule.config).length
                  ? rule.config
                  : null,
              ),
            }),
          ]),
          el('td', {}, [
            el('input', {
              name: 'condition',
              dir: 'ltr',
              value: json(rule.condition),
            }),
          ]),
          el('td', {}, [
            button(
              t('remove'),
              function () {
                tbody.removeChild(tr);
              },
              'secondary',
            ),
          ]),
        ]);
        tbody.appendChild(tr);
      }

      body.rules.forEach(row);
      var schema = el(
        'ul',
        { class: 'souq-schema' },
        body.schema.map(function (entry) {
          return el('li', {}, [
            el('bdi', { text: label(entry) }),
            ' ',
            el('code', { text: entry.code }),
            entry.required ? ' *' : '',
          ]);
        }),
      );

      function collect() {
        var rules = [];
        var ok = true;
        Array.prototype.forEach.call(
          tbody.querySelectorAll('tr'),
          function (tr) {
            var get = function (name) {
              return tr.querySelector('[name="' + name + '"]').value;
            };
            var parse = function (name) {
              var raw = get(name).trim();
              if (!raw) return name === 'config' ? {} : null;
              try {
                return JSON.parse(raw);
              } catch (e) {
                ok = false;
                say(t('invalid_json') + ' (' + t(name) + ')', 'error');
                return null;
              }
            };
            var required = get('required');
            rules.push({
              definition: get('definition'),
              mode: get('mode'),
              required: required === '' ? null : required === 'true',
              position: get('position') === '' ? null : Number(get('position')),
              config: parse('config'),
              condition: parse('condition'),
            });
          },
        );
        return ok ? rules : null;
      }

      clear(section);
      section.appendChild(el('h3', { text: t('rules') }));
      section.appendChild(
        el('p', { class: 'souq-hint', text: t('rules_hint') }),
      );
      section.appendChild(table);
      section.appendChild(
        buttons([
          button(
            t('add_rule'),
            function () {
              row({
                definition: choices.length ? choices[0][0] : '',
                mode: 'enable',
                required: null,
                config: {},
              });
            },
            'secondary',
          ),
          button(t('save_rules'), function () {
            var rules = collect();
            if (!rules) return;
            api('PUT', '/categories/' + category.id + '/attributes', {
              rules: rules,
            })
              .then(function (result) {
                say(t('saved'), 'success');
                drawRules(section, category, defs, result);
              })
              .catch(ignore);
          }),
        ]),
      );
      section.appendChild(el('h3', { text: t('effective_schema') }));
      section.appendChild(schema);
    }

    load();
  }

  // -------------------------------------------------------------- attributes

  function attributesPage() {
    var listing = el('div', { class: 'souq-list' });
    var panel = el('section', { class: 'souq-panel' });
    var defs = [];

    root.appendChild(
      buttons([
        button(t('new_attribute'), function () {
          edit(null);
        }),
      ]),
    );
    root.appendChild(el('div', { class: 'souq-columns' }, [listing, panel]));

    function load() {
      return api('GET', '/attribute_definitions').then(function (body) {
        defs = body.attribute_definitions;
        clear(listing);
        listing.appendChild(
          el(
            'ul',
            { class: 'souq-flat' },
            defs.map(function (def) {
              return el(
                'li',
                { class: def.active ? '' : 'souq-row--inactive' },
                [
                  el(
                    'button',
                    {
                      type: 'button',
                      class: 'souq-label',
                      onclick: function () {
                        edit(def);
                      },
                    },
                    [
                      el('bdi', { text: label(def) }),
                      ' ',
                      el('code', { text: def.code }),
                      ' · ' + def.data_type,
                    ],
                  ),
                ],
              );
            }),
          ),
        );
      });
    }

    function edit(def) {
      clear(panel);
      var isNew = !def;
      var data = def || {
        data_type: 'single_option',
        searchable: true,
        active: true,
        position: 0,
      };
      var types = [
        'single_option',
        'multi_option',
        'integer',
        'decimal',
        'boolean',
        'text',
        'date',
      ];
      var widgets = ['', 'select', 'multi_select', 'range', 'toggle', 'none'];
      var pilots = [['', t('none')]].concat(
        defs
          .filter(function (d) {
            return d.data_type === 'single_option' && d.code !== data.code;
          })
          .map(function (d) {
            return [d.code, d.code];
          }),
      );
      var form = el(
        'form',
        {
          class: 'souq-form',
          onsubmit: function (e) {
            e.preventDefault();
          },
        },
        [
          el('h2', {
            text: isNew
              ? t('new_attribute')
              : t('edit_attribute') + ' — ' + data.code,
          }),
          field('code', data.code, { readonly: !isNew }),
          el('div', { class: 'souq-pair' }, [
            field('name_en', data.name_en, { dir: 'ltr' }),
            field('name_ar', data.name_ar, { dir: 'rtl' }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('data_type', data.data_type, {
              type: 'select',
              choices: types.map(function (v) {
                return [v, v];
              }),
            }),
            field('filter_widget', data.filter_widget, {
              type: 'select',
              choices: widgets.map(function (v) {
                return [v, v || t('none')];
              }),
            }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('min_value', data.min_value, { type: 'number' }),
            field('max_value', data.max_value, { type: 'number' }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('unit', data.unit),
            field('max_length', data.max_length, { type: 'number' }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('depends_on', data.depends_on, {
              type: 'select',
              choices: pilots,
            }),
            field('position', data.position, { type: 'number' }),
          ]),
          field('searchable', data.searchable, { type: 'checkbox' }),
          field('active', data.active, { type: 'checkbox' }),
        ],
      );
      var names = [
        'name_en',
        'name_ar',
        'data_type',
        'filter_widget',
        'min_value',
        'max_value',
        'unit',
        'max_length',
        'depends_on',
        'position',
        'searchable',
        'active',
      ];
      var numeric = ['min_value', 'max_value', 'max_length', 'position'];
      form.appendChild(
        buttons([
          button(isNew ? t('create') : t('save'), function () {
            var payload = read(
              form,
              isNew ? ['code'].concat(names) : names,
              numeric,
            );
            var request = isNew
              ? api('POST', '/attribute_definitions', payload)
              : api('PATCH', '/attribute_definitions/' + data.code, payload);
            request
              .then(function (body) {
                say(t('saved'), 'success');
                return load().then(function () {
                  edit(body.attribute_definition);
                  return null;
                });
              })
              .catch(ignore);
          }),
          button(
            t('cancel'),
            function () {
              clear(panel);
            },
            'secondary',
          ),
        ]),
      );
      panel.appendChild(form);
      if (
        !isNew &&
        (data.data_type === 'single_option' ||
          data.data_type === 'multi_option')
      )
        options(data);
    }

    function options(def) {
      var section = el('section', { class: 'souq-options' }, [
        el('h3', { text: t('options') }),
      ]);
      var table = el('table', { class: 'table' }, [
        el('thead', {}, [
          el(
            'tr',
            {},
            [
              'code',
              'name_en',
              'name_ar',
              'parent_code',
              'position',
              'active',
              '',
            ].map(function (k) {
              return el('th', { text: k ? t(k) : '' });
            }),
          ),
        ]),
      ]);
      var tbody = el('tbody');
      table.appendChild(tbody);

      function row(option) {
        var isNew = !option.id;
        var active = el('input', { type: 'checkbox', name: 'active' });
        active.checked = option.active !== false;
        var tr = el('tr', {}, [
          el('td', {}, [
            el('input', {
              name: 'code',
              value: option.code || '',
              readonly: !isNew || null,
              dir: 'ltr',
            }),
          ]),
          el('td', {}, [
            el('input', {
              name: 'name_en',
              value: option.name_en || '',
              dir: 'ltr',
            }),
          ]),
          el('td', {}, [
            el('input', {
              name: 'name_ar',
              value: option.name_ar || '',
              dir: 'rtl',
            }),
          ]),
          el('td', {}, [
            el('input', {
              name: 'parent_code',
              value: option.parent_code || '',
              dir: 'ltr',
              disabled: !def.depends_on || null,
            }),
          ]),
          el('td', {}, [
            el('input', {
              name: 'position',
              type: 'number',
              min: 0,
              value: option.position || 0,
            }),
          ]),
          el('td', {}, [active]),
          el('td', {}, [
            button(isNew ? t('add') : t('save'), function () {
              var payload = read(
                tr,
                isNew
                  ? [
                      'code',
                      'name_en',
                      'name_ar',
                      'parent_code',
                      'position',
                      'active',
                    ]
                  : ['name_en', 'name_ar', 'parent_code', 'position', 'active'],
                ['position'],
              );
              if (!def.depends_on) delete payload.parent_code;
              var path =
                '/attribute_definitions/' +
                def.code +
                '/options' +
                (isNew ? '' : '/' + option.id);
              api(isNew ? 'POST' : 'PATCH', path, payload)
                .then(function () {
                  say(t('saved'), 'success');
                  return load().then(function () {
                    edit(
                      defs.filter(function (d) {
                        return d.code === def.code;
                      })[0],
                    );
                    return null;
                  });
                })
                .catch(ignore);
            }),
          ]),
        ]);
        tbody.appendChild(tr);
      }

      def.options.forEach(row);
      section.appendChild(table);
      section.appendChild(
        buttons([
          button(
            t('new_option'),
            function () {
              row({ active: true, position: def.options.length });
            },
            'secondary',
          ),
        ]),
      );
      panel.appendChild(section);
    }

    load();
  }

  // ----------------------------------------------------------------- markets

  function marketsPage() {
    var listing = el('div', { class: 'souq-list' });
    var panel = el('section', { class: 'souq-panel' });

    root.appendChild(
      buttons([
        button(t('new_market'), function () {
          edit(null);
        }),
      ]),
    );
    root.appendChild(el('div', { class: 'souq-columns' }, [listing, panel]));

    function load() {
      return api('GET', '/markets').then(function (body) {
        clear(listing);
        listing.appendChild(
          el(
            'ul',
            { class: 'souq-flat' },
            body.markets.map(function (market) {
              return el(
                'li',
                { class: market.active ? '' : 'souq-row--inactive' },
                [
                  el(
                    'button',
                    {
                      type: 'button',
                      class: 'souq-label',
                      onclick: function () {
                        edit(market);
                      },
                    },
                    [
                      el('bdi', { text: label(market) }),
                      ' ',
                      el('code', { text: market.code }),
                    ],
                  ),
                ],
              );
            }),
          ),
        );
        return body.markets;
      });
    }

    function edit(market) {
      clear(panel);
      var isNew = !market;
      var data = market || { active: true, position: 0, categories: [] };
      var form = el(
        'form',
        {
          class: 'souq-form',
          onsubmit: function (e) {
            e.preventDefault();
          },
        },
        [
          el('h2', {
            text: isNew
              ? t('new_market')
              : t('edit_market') + ' — ' + data.code,
          }),
          field('code', data.code, { readonly: !isNew }),
          el('div', { class: 'souq-pair' }, [
            field('name_en', data.name_en, { dir: 'ltr' }),
            field('name_ar', data.name_ar, { dir: 'rtl' }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('description_en', data.description_en, {
              type: 'textarea',
              dir: 'ltr',
            }),
            field('description_ar', data.description_ar, {
              type: 'textarea',
              dir: 'rtl',
            }),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('icon', data.icon),
            field('color', data.color),
          ]),
          el('div', { class: 'souq-pair' }, [
            field('cover_url', data.cover_url, { dir: 'ltr' }),
            field('position', data.position, { type: 'number' }),
          ]),
          field('active', data.active, { type: 'checkbox' }),
          field('market_categories', data.categories.join('\n'), {
            type: 'textarea',
            rows: 6,
            dir: 'ltr',
          }),
        ],
      );
      var names = [
        'name_en',
        'name_ar',
        'description_en',
        'description_ar',
        'icon',
        'color',
        'cover_url',
        'position',
        'active',
      ];
      form.appendChild(
        buttons([
          button(isNew ? t('create') : t('save'), function () {
            var payload = read(form, isNew ? ['code'].concat(names) : names, [
              'position',
            ]);
            var codes = form
              .querySelector('[name="market_categories"]')
              .value.split(/\s+/)
              .filter(Boolean);
            var request = isNew
              ? api('POST', '/markets', payload)
              : api('PATCH', '/markets/' + data.code, payload);
            request
              .then(function (body) {
                return api(
                  'PUT',
                  '/markets/' + body.market.code + '/categories',
                  { categories: codes },
                );
              })
              .then(function (body) {
                say(t('saved'), 'success');
                return load().then(function () {
                  edit(body.market);
                  return null;
                });
              })
              .catch(ignore);
          }),
          button(
            t('cancel'),
            function () {
              clear(panel);
            },
            'secondary',
          ),
        ]),
      );
      panel.appendChild(form);
    }

    load();
  }

  // ---------------------------------------------------------------- settings

  function settingsPage() {
    var panel = el('section', { class: 'souq-panel' });
    root.appendChild(panel);

    function edit(settings) {
      clear(panel);
      var form = el(
        'form',
        {
          class: 'souq-form',
          onsubmit: function (e) {
            e.preventDefault();
          },
        },
        [
          field('story_ttl_hours', settings.story_ttl_hours, {
            type: 'number',
          }),
          el('p', { class: 'souq-hint', text: t('story_ttl_hint') }),
        ],
      );
      form.appendChild(
        buttons([
          button(t('save'), function () {
            api(
              'PATCH',
              '/settings',
              read(form, ['story_ttl_hours'], ['story_ttl_hours']),
            )
              .then(function (body) {
                say(t('saved'), 'success');
                edit(body.settings);
                return null;
              })
              .catch(ignore);
          }),
        ]),
      );
      panel.appendChild(form);
    }

    api('GET', '/settings')
      .then(function (body) {
        edit(body.settings);
        return null;
      })
      .catch(ignore);
  }

  // -------------------------------------------------------------------- boot

  clear(root);
  root.appendChild(notice);
  if (page === 'categories') categoriesPage();
  else if (page === 'attributes') attributesPage();
  else if (page === 'markets') marketsPage();
  else if (page === 'settings') settingsPage();
})();
